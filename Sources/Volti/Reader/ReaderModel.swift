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
    var queue: PlaybackQueue<Score>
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
    @ObservationIgnored var autoturn: (AutoturnCounter.Event) -> Void = { _ in }
    @ObservationIgnored var turn: (TurnDirection) -> Void = { _ in }
    #if VOLTI_REMOTE
    @ObservationIgnored var remoteCanvas: () -> PageCanvas? = { nil }
    #endif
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
    @ObservationIgnored var onPageChange: (LastPosition) -> Void = { _ in }
    @ObservationIgnored private var restoredHalf: Int

    init(score: Score, source: PDFSource, queue: PlaybackQueue<Score>, startPage: Int? = nil, renderer preloaded: PageRenderer? = nil) {
        self.score = score
        self.queue = queue
        currentPage = startPage ?? score.lastPage
        restoredHalf = startPage == nil ? score.lastHalf : 0
        if let preloaded {
            adopt(preloaded)
        } else {
            loadTask = Task { await load(source: source) }
        }
    }

    var title: String { score.title }

    func loaded() async { await loadTask?.value }

    func beginAnnotating() {
        guard let annotations, renderer != nil else { return }
        onAnnotate()
        annotations.beginEditing(page: physicalPage)
    }

    func attach(storage: ReaderStorage) {
        self.storage = storage
        guard let scoreID = score.id else { return }
        let annotations = AnnotationModel(scoreID: scoreID, store: AnnotationStore(dbQueue: storage.dbQueue))
        self.annotations = annotations
        Task { flaggedPages = (try? await storage.flaggedPages(scoreID: scoreID)) ?? [] }
        Task { await reloadLinks() }
        Task { await reloadButtons() }
        Task { await reloadAdjustments() }
    }

    func reloadAdjustments() async {
        guard let storage, let scoreID = score.id, let renderer else { return }
        let stored: PageAdjustments
        do { stored = try await storage.adjustments(scoreID: scoreID) } catch {
            DebugLog.write("adjustments load failed: \(error)")
            return
        }
        if stored != renderer.adjustmentsInUse { applyAdjustments(stored, to: renderer) }
        restoreHalf(in: renderer)
    }

    private func restoreHalf(in renderer: PageRenderer) {
        defer { restoredHalf = 0 }
        guard restoredHalf > 0 else { return }
        let target = renderer.virtualPage(for: LastPosition(page: physicalPage, half: restoredHalf))
        if target != currentPage {
            currentPage = target
            jump(target)
        }
    }

    var adjustments: PageAdjustments { renderer?.adjustmentsInUse ?? PageAdjustments() }

    var physicalPageCount: Int { renderer?.physicalCount ?? pageCount }
    var lastPosition: LastPosition {
        let physical = physicalPage
        return LastPosition(page: physical, half: max(0, currentPage - (renderer?.virtualPage(of: physical) ?? currentPage)))
    }
    var physicalPage: Int { renderer?.physical(of: currentPage) ?? currentPage }

    /// Persists and shows new adjustments. Nothing is rewritten in the PDF.
    func setAdjustments(_ new: PageAdjustments) {
        guard let renderer, let storage, let scoreID = score.id else { return }
        applyAdjustments(new, to: renderer)
        Task {
            do { try await storage.setAdjustments(new, scoreID: scoreID) } catch { DebugLog.write("adjustments save failed: \(error)") }
        }
    }

    /// Shows a physical page, for bookmarks, links, search hits and other whole-page references.
    func show(physicalPage page: Int, at point: CGPoint? = nil) {
        jump(renderer?.virtualPage(of: page, containing: point) ?? page)
    }

    private func applyAdjustments(_ new: PageAdjustments, to renderer: PageRenderer) {
        let position = lastPosition
        renderer.setAdjustments(new, marginZoom: score.marginZoom)
        pageCount = renderer.pageCount
        currentPage = renderer.virtualPage(for: position)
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
        let page = renderer?.virtualPage(of: link.toPage, containing: CGPoint(x: link.toX, y: link.toY)) ?? link.toPage
        jump(page)
        arrive(page, link.toX, link.toY)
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
        case .goTo: show(physicalPage: (Int(button.value) ?? 1) - 1)
        case .metronome, .tempo, .pitch, .openLink: performExternal(button)
        }
    }

    var numbering: PageNumbering { PageNumbering(first: score.firstPageNumber, count: pageCount) }

    var pageRangeLabel: String {
        let first = numbering.label(currentPage)
        guard visiblePageCount > 1 else { return "p. \(first) of \(numbering.lastLabel)" }
        let last = numbering.label(currentPage + visiblePageCount - 1)
        return "pp. \(first)-\(last) of \(numbering.lastLabel)"
    }

    var isCurrentPageFlagged: Bool { flaggedPages.contains(physicalPage) }

    func updateMetadata(_ updated: Score) {
        guard updated.id == score.id else { return }
        let changed = score.marginZoom != updated.marginZoom
        score = updated
        if changed, let renderer { applyAdjustments(renderer.adjustmentsInUse, to: renderer) }
    }

    func updateFlags(_ pages: Set<Int>) { flaggedPages = pages }

    func toggleFlag() {
        guard let storage, let scoreID = score.id else { return }
        let page = physicalPage
        let flag = !flaggedPages.contains(page)
        if flag { flaggedPages.insert(page) } else { flaggedPages.remove(page) }
        Task { try? await storage.setFlag(flag, page: page, scoreID: scoreID) }
    }

    var nextInQueue: Score? { queue.moved(by: 1)?.current }
    var previousInQueue: Score? { queue.moved(by: -1)?.current }

    func positionDidChange(_ position: ReadingPosition) {
        isHalfStep = position.half
        guard position.page != currentPage else { return }
        currentPage = position.page
        DebugLog.write("page \(position.page + 1)/\(pageCount) of \(score.title)")
        onPageChange(lastPosition)
    }


    private func load(source: PDFSource) async {
        adopt(await PageRenderer.load(source: source))
    }

    private func adopt(_ loaded: PageRenderer?) {
        if let loaded {
            loaded.setAdjustments(loaded.adjustmentsInUse, marginZoom: score.marginZoom)
            currentPage = loaded.virtualPage(of: currentPage)
        }
        renderer = loaded
        pageCount = loaded?.pageCount ?? 0
        currentPage = min(currentPage, max(0, pageCount - 1))
        isLoading = false
        if storage != nil { Task { await reloadAdjustments() } }
    }
}
