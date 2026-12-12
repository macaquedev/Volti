import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class TabsModel {
    private(set) var tabs: [ReaderModel] = []
    private(set) var activeID: ReaderModel.ID?
    private(set) var history: [Score] = []

    @ObservationIgnored private let store: ScoreStore
    @ObservationIgnored private let shell: ShellModel
    @ObservationIgnored private var flippingFrom: Set<ReaderModel.ID> = []

    init(store: ScoreStore, shell: ShellModel) {
        self.store = store
        self.shell = shell
    }

    var active: ReaderModel? { tabs.first { $0.id == activeID } }
    var isEmpty: Bool { tabs.isEmpty }

    func open(_ score: Score, queue: [Score] = [], inNewTab: Bool = false, startPage: Int? = nil) {
        if let existing = tabs.first(where: { $0.score.id == score.id }), startPage == nil {
            activeID = existing.id
            return
        }
        if let current = active { history.append(current.score) }
        let model = makeModel(score, queue: queue, startPage: startPage)
        if inNewTab || tabs.isEmpty {
            tabs.append(model)
        } else if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            tabs[index].pageSaver?.flush()
            tabs[index] = model
        }
        activeID = model.id
        let store = store
        Task { try? await store.markOpened(score) }
    }

    func goBack() {
        guard let previous = history.popLast() else { return }
        let model = makeModel(previous, queue: active?.queue ?? [], startPage: nil)
        if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            tabs[index] = model
        } else {
            tabs.append(model)
        }
        activeID = model.id
    }

    func activate(_ id: ReaderModel.ID) { activeID = id }

    func close(_ id: ReaderModel.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].pageSaver?.flush()
        tabs.remove(at: index)
        if activeID == id { activeID = tabs.indices.contains(index) ? tabs[index].id : tabs.last?.id }
    }

    func forget(scoreID: Int64?) {
        for tab in tabs where tab.score.id == scoreID { close(tab.id) }
    }

    private func flip(_ direction: TurnDirection, snapshot: CGImage?, from model: ReaderModel) -> Bool {
        guard !flippingFrom.contains(model.id),
              let target = direction == .next ? model.nextInQueue : model.previousInQueue,
              tabs.contains(where: { $0.id == model.id }) else { return false }
        flippingFrom.insert(model.id)
        model.pageSaver?.flush()
        let startPage = direction == .next ? 0 : max(0, target.pageCount - 1)
        let flipped = makeModel(target, queue: model.queue, startPage: startPage)
        if let snapshot { flipped.incomingTurn = (snapshot, direction) }
        Task {
            await flipped.loaded()
            _ = await flipped.renderer?.preview(index: startPage, pixelSize: Self.previewWarmSize)
            flippingFrom.remove(model.id)
            guard let index = tabs.firstIndex(where: { $0.id == model.id }) else { return }
            tabs[index] = flipped
            if activeID == model.id { activeID = flipped.id }
            let store = store
            Task { try? await store.markOpened(target) }
        }
        return true
    }

    private static let previewWarmSize = CGSize(width: 2048, height: 2732)

    private func makeModel(_ score: Score, queue: [Score], startPage: Int?) -> ReaderModel {
        let model = ReaderModel(score: score, url: store.fileURL(for: score), queue: queue, startPage: startPage)
        if let id = score.id {
            let store = store
            model.pageSaver = PageSaver { page in try? await store.saveLastPage(page, for: id) }
            model.onPageChange = { [weak model] page in model?.pageSaver?.schedule(page) }
        }
        model.attach(storage: ReaderStorage(dbQueue: store.dbQueue))
        model.onToggleControls = { [shell] in shell.toggleControls() }
        model.onShowDisplayOptions = { [shell] in shell.showDisplayOptionsFromPage() }
        model.onAnnotate = { [shell] in shell.dismissMenu() }
        model.onFlip = { [weak self, weak model] direction, snapshot in
            guard let self, let model else { return false }
            return flip(direction, snapshot: snapshot, from: model)
        }
        return model
    }
}
