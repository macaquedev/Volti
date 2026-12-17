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
    struct PageNotice: Identifiable {
        enum Content { case turns(split: Bool), flag(Bool) }
        let id = UUID()
        let content: Content
    }
    var pageNotice: PageNotice?
    @ObservationIgnored private var flagRequest: UInt64 = 0
    var noteSession = ScoreNoteSession()
    private(set) var pageCount = 0
    var queue: PlaybackQueue<Score>
    private(set) var flaggedPages: Set<Int> = []
    private(set) var links: [PageLink] = []
    private(set) var buttons: [PageButton] = []
    @ObservationIgnored var onMarkersChange: () -> Void = {}
    @ObservationIgnored var onPageEditError: (String) -> Void = { DebugLog.write($0) }
    @ObservationIgnored var otherReaders: () -> [ReaderModel] = { [] }
    @ObservationIgnored private var savedPages: ReaderStorage.Pages?
    let documentHash: String
    @ObservationIgnored var arrive: (_ page: Int, _ x: Double, _ y: Double) -> Void = { _, _, _ in }
    @ObservationIgnored var highlightText: (_ page: Int, _ area: CGRect) -> Void = { _, _ in }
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
    @ObservationIgnored var onShowDisplayOptions: (Bool?) -> Void = { _ in }
    @ObservationIgnored var onAnnotate: (ReaderModel) -> Bool = { _ in true }
    @ObservationIgnored var onFlip: (TurnDirection, CGImage?) -> Bool = { _, _ in false }
    /// The previous score's last view, for the reader to turn away from when this score was flipped to.
    @ObservationIgnored var incomingTurn: (snapshot: CGImage, direction: TurnDirection)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored var onPageChange: (LastPosition) -> Void = { _ in }
    @ObservationIgnored private var restoredHalf: Int

    init(score: Score, source: PDFSource, queue: PlaybackQueue<Score>, startPage: Int? = nil, renderer preloaded: PageRenderer? = nil) {
        self.score = score
        documentHash = score.sha256
        self.queue = queue
        currentPage = max(0, min(startPage ?? score.lastPage, score.pageCount - 1))
        restoredHalf = startPage == nil ? score.lastHalf : 0
        if let preloaded {
            adopt(preloaded)
        } else {
            loadTask = Task { await load(source: source) }
        }
    }

    var title: String { score.title }

    func loaded() async { await loadTask?.value }

    var pencilActivity = PencilActivity()
    @ObservationIgnored weak var pencilSurface: UIView?

    func beginAnnotating(pencil: Bool = false) {
        guard let annotations, renderer != nil, onAnnotate(self) else { return }
        guard !annotations.isEditing else { return }
        let exit = UserDefaults.standard.string(forKey: PencilPreferences.exit).flatMap(PencilPreferences.Exit.init(rawValue:))
        pencilActivity.exit = pencil ? (exit ?? .never) : .never
        annotations.beginEditing(page: physicalPage)
    }

    func attach(storage: ReaderStorage) {
        self.storage = storage
        guard let scoreID = score.documentID else { return }
        let document = AnnotationDocument(scoreID: scoreID, sha256: documentHash, addedAt: score.documentAddedAt)
        let annotations = AnnotationModel(document: document, store: AnnotationStore(dbQueue: storage.dbQueue))
        self.annotations = annotations
        annotations.markerReader = self
        Task { flaggedPages = (try? await storage.flaggedPages(scoreID: scoreID)) ?? [] }
        Task { [weak self] in
            do {
                let snapshot = try await storage.loadPages(scoreID: scoreID)
                // A save in another reader may have already installed a newer snapshot.
                guard let self, savedPages == nil else { return }
                accept(snapshot)
            } catch { self?.onPageEditError(error.localizedDescription) }
        }
    }

    func accept(_ pages: ReaderStorage.Pages, localGuide: Bool = false) {
        // Crops already refresh the canvas. Don't replace it after its own drag.
        let refreshGuide: Bool
        if !localGuide, isHalfStep, renderer?.adjustmentsInUse == pages.adjustments,
           let key = guideKey(for: currentPage) {
            refreshGuide = savedPages?.halfTurnGuides[key] != pages.halfTurnGuides[key]
        } else {
            refreshGuide = false
        }
        savedPages = pages
        if let renderer { applySavedAdjustments(to: renderer) }
        if refreshGuide { onCropsChange() }
        updateMarkers()
    }

    private func guideKey(for virtualPage: Int) -> LastPosition? {
        guard let renderer, (0..<renderer.pageCount).contains(virtualPage) else { return nil }
        var key = renderer.position(of: virtualPage)
        key.page += renderer.documentRange.lowerBound
        return key
    }

    func halfTurnGuide(for virtualPage: Int) -> CGFloat? {
        guard let key = guideKey(for: virtualPage) else { return nil }
        return savedPages?.halfTurnGuides[key]
    }

    /// The canvas previews the drag locally. Publish only its final position.
    @discardableResult
    func setHalfTurnGuide(_ fraction: CGFloat?, for virtualPage: Int) -> Bool {
        guard isHalfStep, currentPage == virtualPage, let key = guideKey(for: virtualPage),
              let savedPages, savedPages.adjustments == adjustments else {
            onCropsChange()
            return false
        }
        let original = savedPages.halfTurnGuides[key]
        guard original != fraction else { return true }
        let saved = commit(.halfTurnGuide(key, adjustments: adjustments, from: original, to: fraction))
        if !saved { onCropsChange() }
        return saved
    }

    private func updateMarkers() {
        guard let savedPages else { return }
        let range = score.documentRange
        let links = savedPages.links.filter { range.contains($0.fromPage) && range.contains($0.toPage) }
        let buttons = savedPages.buttons.filter { range.contains($0.page) }
        guard self.links != links || self.buttons != buttons else { return }
        self.links = links
        self.buttons = buttons
        onMarkersChange()
    }

    private func applySavedAdjustments(to renderer: PageRenderer) {
        guard let savedAdjustments = savedPages?.adjustments else { return }
        if savedAdjustments != renderer.adjustmentsInUse { applyAdjustments(savedAdjustments, to: renderer) }
        restoreHalf(in: renderer)
    }

    var editableRange: Range<Int>? {
        guard let renderer, renderer.documentRange == score.documentRange, score.sha256 == documentHash else { return nil }
        return renderer.documentRange
    }

    func publish(_ pages: ReaderStorage.Pages, localGuide: Bool = false) {
        accept(pages, localGuide: localGuide)
        for model in otherReaders() { model.accept(pages) }
    }

    /// Save and publish on the main actor in commit order, including background tabs.
    @discardableResult
    func commit(_ change: ReaderStorage.Change) -> Bool {
        guard let storage, let document = annotations?.document, let editableRange else { return false }
        do {
            let pages = try storage.commit(change, scoreID: document.scoreID, sha256: document.sha256,
                                           addedAt: document.addedAt, documentRange: editableRange)
            let localGuide = if case .halfTurnGuide = change { true } else { false }
            publish(pages, localGuide: localGuide)
            return true
        } catch {
            onPageEditError(error.localizedDescription)
            return false
        }
    }

    private func restoreHalf(in renderer: PageRenderer) {
        defer { restoredHalf = 0 }
        guard restoredHalf > 0 else { return }
        let target = renderer.virtualPage(for: LastPosition(page: relativePage, half: restoredHalf))
        if target != currentPage {
            currentPage = target
            jump(target)
        }
    }

    var adjustments: PageAdjustments { renderer?.adjustmentsInUse ?? PageAdjustments() }

    var physicalPageCount: Int { renderer?.physicalCount ?? pageCount }
    var lastPosition: LastPosition {
        guard var position = renderer?.position(of: currentPage) else {
            return LastPosition(page: currentPage, half: restoredHalf)
        }
        // The renderer may arrive before the saved page splits.
        if restoredHalf > 0 { position.half = restoredHalf }
        return position
    }

    /// Saved positions and new tabs are relative to this entry; all ink and markers
    /// refer to the physical page of the parent PDF, including during loading.
    var relativePage: Int { lastPosition.page }
    var physicalPage: Int { renderer?.physical(of: currentPage) ?? score.documentOffset + currentPage }

    /// Shows a physical page, for bookmarks, links, search hits and other whole-page references.
    func show(physicalPage page: Int, at point: CGPoint? = nil) {
        guard let target = renderer?.virtualPage(of: page, containing: point) else { return }
        jump(target)
    }

    private func applyAdjustments(_ new: PageAdjustments, to renderer: PageRenderer) {
        let position = lastPosition
        guard renderer.setAdjustments(new, marginZoom: score.marginZoom, documentRange: score.documentRange) else {
            self.renderer = nil
            pageCount = 0
            return
        }
        pageCount = renderer.pageCount
        currentPage = renderer.virtualPage(for: position)
        onCropsChange()
    }

    func deleteLink(_ link: PageLink) { commit(.removeLink(link)) }

    func follow(_ link: PageLink) {
        guard links.contains(link),
              let page = renderer?.virtualPage(of: link.toPage, containing: CGPoint(x: link.toX, y: link.toY)) else { return }
        jump(page)
        arrive(page, link.toX, link.toY)
    }

    func deleteButton(_ button: PageButton) { commit(.removeButton(button)) }

    func press(_ button: PageButton, partialTurn: () -> Void) {
        guard buttons.contains(button) else { return }
        switch button.action {
        case .nextScore: _ = onFlip(.next, nil)
        case .previousScore: _ = onFlip(.previous, nil)
        case .partialTurn: partialTurn()
        case .fullTurn: jump(min(pageCount - 1, currentPage + max(1, visiblePageCount)))
        case .goTo:
            if let page = ButtonDestination.legacyPage(button.value) {
                show(physicalPage: page)
            } else {
                performExternal(button)
            }
        case .note: noteSession.showButton(button.value, page: button.page)
        case .metronome, .tempo, .seekAudio, .playAudio, .pitch, .midi, .openLink: performExternal(button)
        }
    }

    var numbering: PageNumbering { PageNumbering(first: score.firstPageNumber, count: pageCount) }

    var pageRangeLabel: String {
        let first = numbering.label(currentPage)
        let last = min(currentPage + visiblePageCount - 1, pageCount - 1)
        let span = last > currentPage ? "pp. \(first)-\(numbering.label(last))" : "p. \(first)"
        return "\(span) of \(numbering.lastLabel)" + (score.isItemBookmark ? " (Bookmark)" : "")
    }

    var isCurrentPageFlagged: Bool { flaggedPages.contains(physicalPage) }

    func updateMetadata(_ updated: Score) {
        guard updated.id == score.id else { return }
        let rangeChanged = score.documentRange != updated.documentRange
        let changed = rangeChanged || score.marginZoom != updated.marginZoom
        score = updated
        if changed, let renderer { applyAdjustments(renderer.adjustmentsInUse, to: renderer) }
        if rangeChanged { updateMarkers() }
    }

    func updateFlags(_ pages: Set<Int>) { flaggedPages = pages }

    func toggleFlag(ifCurrently expected: Bool? = nil, onSaved: ((Bool) -> Void)? = nil) {
        guard let storage, let document = annotations?.document, let range = editableRange else { return }
        let page = physicalPage
        let current = flaggedPages.contains(page)
        if let expected, current != expected { return }
        let flag = !current
        flagRequest &+= 1
        let request = flagRequest
        if flag { flaggedPages.insert(page) } else { flaggedPages.remove(page) }
        Task {
            do {
                try await storage.setFlag(flag, page: page, document: document, documentRange: range)
                guard request == flagRequest, page == physicalPage, range == editableRange,
                      isCurrentPageFlagged == flag else { return }
                onSaved?(flag)
            } catch {
                if let saved = try? await storage.flaggedPages(scoreID: document.scoreID) { updateFlags(saved) }
                onPageEditError(error.localizedDescription)
            }
        }
    }

    func positionDidChange(_ position: ReadingPosition) {
        guard (0..<pageCount).contains(position.page) else { return }
        isHalfStep = position.half
        guard position.page != currentPage else { return }
        noteSession.dismiss()
        restoredHalf = 0
        currentPage = position.page
        DebugLog.write("page \(position.page + 1)/\(pageCount) of \(score.title)")
        onPageChange(lastPosition)
    }


    private func load(source: PDFSource) async {
        adopt(await PageRenderer.load(source: source, documentRange: score.documentRange))
    }

    private func adopt(_ loaded: PageRenderer?) {
        isLoading = false
        guard let loaded, loaded.setAdjustments(loaded.adjustmentsInUse, marginZoom: score.marginZoom,
                                                 documentRange: score.documentRange) else { return }
        currentPage = loaded.virtualPage(for: LastPosition(page: currentPage, half: restoredHalf))
        renderer = loaded
        pageCount = loaded.pageCount
        applySavedAdjustments(to: loaded)
    }
}
