import CoreGraphics
import UIKit
import Foundation
import Observation

@MainActor
@Observable
final class ReaderModel: Identifiable {
    let id = UUID()
    private(set) var score: Score
    private(set) var renderer: PageRenderer?
    private(set) var isLoading = true
    private(set) var currentPage: Int
    private(set) var isHalfStep = false
    var visiblePageCount = 1
    private(set) var pageCount = 0
    var queue: [Score] = []
    private(set) var flaggedPages: Set<Int> = []
    private(set) var links: [PageLink] = []
    private(set) var buttons: [PageButton] = []
    @ObservationIgnored var onLinksChange: () -> Void = {}
    @ObservationIgnored var onButtonsChange: () -> Void = {}
    @ObservationIgnored var arrive: (_ page: Int, _ x: Double, _ y: Double) -> Void = { _, _, _ in }
    @ObservationIgnored var performExternal: (PageButton) -> Void = { _ in }
    @ObservationIgnored var onCropsChange: () -> Void = {}
    @ObservationIgnored private(set) var storage: ReaderStorage?
    @ObservationIgnored private(set) var annotations: AnnotationModel?

    @ObservationIgnored var pageSaver: PageSaver?
    @ObservationIgnored var jump: (Int) -> Void = { _ in }
    @ObservationIgnored var turn: (TurnDirection) -> Void = { _ in }
    @ObservationIgnored var tap: (CGFloat) -> Void = { _ in }
    @ObservationIgnored var doubleTap: (CGFloat) -> Void = { _ in }
    @ObservationIgnored var swipe: (TurnDirection) -> Void = { _ in }
    @ObservationIgnored var reclaimKeyboardFocus: () -> Void = {}
    @ObservationIgnored var onToggleControls: () -> Void = {}
    @ObservationIgnored var onShowDisplayOptions: () -> Void = {}
    @ObservationIgnored var onAnnotate: () -> Void = {}
    @ObservationIgnored var onFlip: (TurnDirection, CGImage?) -> Bool = { _, _ in false }
    /// The previous score's last view, for the reader to turn away from when this score was flipped to.
    @ObservationIgnored var incomingTurn: (snapshot: CGImage, direction: TurnDirection)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored var onPageChange: (Int) -> Void = { _ in }

    init(score: Score, url: URL, queue: [Score], startPage: Int? = nil, renderer preloaded: PageRenderer? = nil) {
        self.score = score
        self.queue = queue
        currentPage = startPage ?? score.lastPage
        if let preloaded {
            adopt(preloaded)
        } else {
            loadTask = Task { await load(url: url) }
        }
    }

    var title: String { score.title }

    func loaded() async { await loadTask?.value }

    func beginAnnotating() {
        guard let annotations, renderer != nil else { return }
        onAnnotate()
        annotations.beginEditing(page: currentPage)
    }

    func deleteAllAnnotations() { annotations?.deleteAll() }

    func attach(storage: ReaderStorage) {
        self.storage = storage
        guard let scoreID = score.id else { return }
        let annotations = AnnotationModel(scoreID: scoreID, store: AnnotationStore(dbQueue: storage.dbQueue))
        let sync = storage.pdfSync
        annotations.onEditingChange = { isEditing in Task { await sync.setEditing(scoreID, isEditing) } }
        self.annotations = annotations
        Task { flaggedPages = (try? await storage.flaggedPages(scoreID: scoreID)) ?? [] }
        Task { await reloadLinks() }
        Task { await reloadButtons() }
        Task { await reloadCrops() }
    }

    func reloadCrops() async {
        guard let storage, let scoreID = score.id, let renderer else { return }
        let stored = (try? await storage.crops(scoreID: scoreID)) ?? [:]
        guard stored != crops else { return }
        applyCrops(stored, to: renderer)
    }

    var crops: [Int: CGRect] {
        guard let renderer else { return [:] }
        return Dictionary(uniqueKeysWithValues: (0..<pageCount).compactMap { page in
            let rect = renderer.crop(of: page)
            return PageCrop.isFull(rect) ? nil : (page, rect)
        })
    }

    /// Persists and shows new crops. Nothing is rewritten in the PDF.
    func setCrops(_ newCrops: [Int: CGRect]) {
        guard let renderer, let storage, let scoreID = score.id else { return }
        applyCrops(newCrops, to: renderer)
        Task { try? await storage.setCrops(newCrops, scoreID: scoreID) }
    }

    private func applyCrops(_ newCrops: [Int: CGRect], to renderer: PageRenderer) {
        renderer.setCrops(newCrops)
        onCropsChange()
    }

    func reloadLinks() async {
        guard let storage, let scoreID = score.id else { return }
        links = (try? await storage.links(scoreID: scoreID)) ?? []
        onLinksChange()
    }

    func addLink(_ link: PageLink) {
        guard let storage else { return }
        Task { try? await storage.add(link); await reloadLinks() }
    }

    func deleteLink(_ link: PageLink) {
        guard let storage, let id = link.id else { return }
        Task { try? await storage.deleteLink(id: id); await reloadLinks() }
    }

    func follow(_ link: PageLink) {
        jump(link.toPage)
        arrive(link.toPage, link.toX, link.toY)
    }

    func reloadButtons() async {
        guard let storage, let scoreID = score.id else { return }
        buttons = (try? await storage.buttons(scoreID: scoreID)) ?? []
        onButtonsChange()
    }

    func addButton(_ button: PageButton) {
        guard let storage else { return }
        Task { try? await storage.add(button); await reloadButtons() }
    }

    func deleteButton(_ button: PageButton) {
        guard let storage, let id = button.id else { return }
        Task { try? await storage.deleteButton(id: id); await reloadButtons() }
    }

    func press(_ button: PageButton) {
        switch button.action {
        case .nextScore: _ = onFlip(.next, nil)
        case .previousScore: _ = onFlip(.previous, nil)
        case .partialTurn: turn(.next)
        case .fullTurn: jump(min(pageCount - 1, currentPage + max(1, visiblePageCount)))
        case .goTo: jump((Int(button.value) ?? 1) - 1)
        case .metronome, .tempo, .pitch, .openLink: performExternal(button)
        }
    }

    var pageRangeLabel: String {
        let first = currentPage + 1
        guard visiblePageCount > 1 else { return "p. \(first) of \(max(pageCount, 1))" }
        return "pp. \(first)-\(first + visiblePageCount - 1) of \(pageCount)"
    }

    var isCurrentPageFlagged: Bool { flaggedPages.contains(currentPage) }

    func toggleFlag() {
        guard let storage, let scoreID = score.id else { return }
        let page = currentPage
        let flag = !flaggedPages.contains(page)
        if flag { flaggedPages.insert(page) } else { flaggedPages.remove(page) }
        Task { try? await storage.setFlag(flag, page: page, scoreID: scoreID) }
    }

    var nextInQueue: Score? { neighbour(offset: 1) }
    var previousInQueue: Score? { neighbour(offset: -1) }

    func positionDidChange(_ position: ReadingPosition) {
        isHalfStep = position.half
        guard position.page != currentPage else { return }
        currentPage = position.page
        DebugLog.write("page \(position.page + 1)/\(pageCount) of \(score.title)")
        onPageChange(position.page)
    }

    private func neighbour(offset: Int) -> Score? {
        guard let index = queue.firstIndex(where: { $0.id == score.id }) else { return nil }
        let target = index + offset
        return queue.indices.contains(target) ? queue[target] : nil
    }

    private func load(url: URL) async {
        adopt(await PageRenderer.load(url: url))
    }

    private func adopt(_ loaded: PageRenderer?) {
        renderer = loaded
        pageCount = loaded?.pageCount ?? 0
        currentPage = min(currentPage, max(0, pageCount - 1))
        isLoading = false
    }
}
