import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class TabsModel {
    private(set) var tabs: [ReaderModel] = []
    private(set) var activeID: ReaderModel.ID?
    private(set) var history: [(score: Score, queue: PlaybackQueue<Score>)] = []
    /// Name of the setlist placeholder being shown as a blank titled page; any other navigation clears it.
    private(set) var placeholderTitle: String?

    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private let store: ScoreStore
    @ObservationIgnored private let shell: ShellModel
    @ObservationIgnored private var flippingFrom: Set<ReaderModel.ID> = []
    @ObservationIgnored private var preloaded: [Int64: PageRenderer] = [:]
    @ObservationIgnored private var preloadedIDs: [Int64] = []
    @ObservationIgnored private var preloadTask: Task<Void, Never>?

    init(store: ScoreStore, shell: ShellModel, library: LibraryModel) {
        self.library = library
        self.store = store
        self.shell = shell
    }

    var active: ReaderModel? { tabs.first { $0.id == activeID } }
    var isEmpty: Bool { tabs.isEmpty }

    func showPlaceholder(_ title: String) { placeholderTitle = title }

    func open(_ score: Score, queue items: [Score] = [], position: Int? = nil, inNewTab: Bool = false, startPage: Int? = nil) {
        guard active?.annotations?.finishEditing(saving: true) != false else { return }
        placeholderTitle = nil
        let queue = PlaybackQueue(items, playing: score, at: position)
        if !inNewTab, let existing = tabs.first(where: { $0.score.id == score.id }), startPage == nil {
            existing.queue = queue
            preload(queue)
            activeID = existing.id
            return
        }
        if let current = active { history.append((current.score, current.queue)) }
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
        guard !history.isEmpty, active?.annotations?.finishEditing(saving: true) != false else { return }
        placeholderTitle = nil
        guard let previous = history.popLast() else { return }
        let model = makeModel(library.score(id: previous.score.id) ?? previous.score, queue: previous.queue, startPage: nil)
        if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            tabs[index] = model
        } else {
            tabs.append(model)
        }
        activeID = model.id
    }

    func activate(_ id: ReaderModel.ID) {
        guard id != activeID, tabs.contains(where: { $0.id == id }),
              active?.annotations?.finishEditing(saving: true) != false else { return }
        placeholderTitle = nil
        activeID = id
    }

    func flushPositions() {
        for tab in tabs { tab.pageSaver?.flush() }
    }

    func close(_ id: ReaderModel.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        guard tabs[index].annotations?.finishEditing(saving: true) != false else { return }
        tabs[index].pageSaver?.flush()
        tabs.remove(at: index)
        if activeID == id { activeID = tabs.indices.contains(index) ? tabs[index].id : tabs.last?.id }
    }

    func forget(scoreID: Int64?) {
        for tab in tabs where tab.score.id == scoreID { close(tab.id) }
    }

    private func flip(_ direction: TurnDirection, snapshot: CGImage?, from model: ReaderModel) -> Bool {
        guard !shell.audioFlipLocked, model.annotations?.isEditing != true else { return false }
        guard !flippingFrom.contains(model.id),
              let queue = model.queue.moved(by: direction == .next ? 1 : -1),
              let queued = queue.current,
              tabs.contains(where: { $0.id == model.id }) else { return false }
        let target = library.score(id: queued.id) ?? queued
        flippingFrom.insert(model.id)
        model.pageSaver?.flush()
        let startPage = direction == .next ? 0 : max(0, target.pageCount - 1)
        let flipped = makeModel(target, queue: queue, startPage: startPage)
        if let snapshot { flipped.incomingTurn = (snapshot, direction) }
        Task {
            await flipped.loaded()
            _ = await flipped.renderer?.preview(index: startPage, pixelSize: Self.previewWarmSize)
            flippingFrom.remove(model.id)
            guard model.annotations?.isEditing != true,
                  let index = tabs.firstIndex(where: { $0.id == model.id }) else { return }
            placeholderTitle = nil
            tabs[index] = flipped
            if activeID == model.id { activeID = flipped.id }
            let store = store
            Task { try? await store.markOpened(target) }
        }
        return true
    }

    private static let previewWarmSize = CGSize(width: 2048, height: 2732)
    private static let wholeQueueLimit = 40

    /// Opens every score of a setlist-sized queue ahead of time, or the neighbours in a longer one,
    /// with first and last pages warmed, so flipping between scores never waits on a load.
    private func preload(_ playback: PlaybackQueue<Score>) {
        guard let index = playback.index else { return }
        let queue = playback.items
        let wanted = queue.count <= Self.wholeQueueLimit
            ? queue
            : [index - 1, index + 1].filter(queue.indices.contains).map { queue[$0] }
        let ids = wanted.compactMap(\.id)
        guard ids != preloadedIDs else { return }
        preloadedIDs = ids
        preloaded = preloaded.filter { ids.contains($0.key) }
        preloadTask?.cancel()
        let store = store
        preloadTask = Task { [weak self] in
            for target in wanted {
                guard let id = target.id, self?.preloaded[id] == nil else { continue }
                guard let renderer = await PageRenderer.load(source: store.pdfSource(for: target)) else { continue }
                guard !Task.isCancelled, let self else { return }
                renderer.setAdjustments(library.adjustments[id] ?? PageAdjustments(),
                                        marginZoom: library.score(id: id)?.marginZoom ?? target.marginZoom)
                preloaded[id] = renderer
                _ = await renderer.preview(index: 0, pixelSize: Self.previewWarmSize)
                _ = await renderer.preview(index: renderer.pageCount - 1, pixelSize: Self.previewWarmSize)
            }
        }
    }

    @ObservationIgnored var onPageTurn: () -> Void = {}
    @ObservationIgnored var onAnnotationError: (String) -> Void = { _ in }
    @ObservationIgnored var runExternalButton: (PageButton) -> Void = { _ in }

    private func makeModel(_ score: Score, queue: PlaybackQueue<Score>, startPage: Int?) -> ReaderModel {
        let model = ReaderModel(
            score: score, source: store.pdfSource(for: score), queue: queue, startPage: startPage,
            renderer: score.id.flatMap { preloaded[$0] })
        preload(queue)
        if let id = score.id {
            let store = store
            model.pageSaver = PageSaver { position in try? await store.saveLastPosition(position, for: id) }
            model.onPageChange = { [weak model, weak self] position in
                model?.pageSaver?.schedule(position)
                self?.onPageTurn()
            }
        }
        model.attach(storage: ReaderStorage(dbQueue: store.dbQueue))
        model.annotations?.onError = onAnnotationError
        model.annotations?.onCommit = { [weak self, weak model] snapshot in
            guard let self, let model else { return }
            for tab in tabs where tab !== model && tab.score.id == model.score.id {
                tab.annotations?.refresh(snapshot)
            }
        }
        model.onToggleControls = { [shell] in shell.toggleControls() }
        model.onShowDisplayOptions = { [shell] in shell.showDisplayOptionsFromPage() }
        model.onAnnotate = { [shell] in shell.dismissMenu() }
        model.performExternal = { [weak self] in self?.runExternalButton($0) }
        model.onFlip = { [weak self, weak model] direction, snapshot in
            guard let self, let model else { return false }
            return flip(direction, snapshot: snapshot, from: model)
        }
        return model
    }
}
