import CoreGraphics
import Foundation
import Observation

@MainActor
@Observable
final class TabsModel {
    private(set) var tabs: [ReaderModel] = []
    private(set) var activeID: ReaderModel.ID? {
        didSet {
            if let oldValue, oldValue != activeID {
                flipTargets[oldValue] = nil
                shell.showsScoreOptions = false
            }
            preload()
        }
    }
    private(set) var history: [(score: Score, queue: PlaybackQueue<Score>)] = []

    private struct ClosedTab {
        // queue.current retains a Page bookmark even when its reader shows the parent.
        let queue: PlaybackQueue<Score>
        let page: Int
    }
    private var tabHistory = TabHistory<ClosedTab>()
    var undoTabTitle: String? { tabHistory.title(.undo, canClose: tabs.count > 1) }
    var redoTabTitle: String? { tabHistory.title(.redo, canClose: tabs.count > 1) }

    /// A placeholder is a playable occurrence, independent of the PDF below it.
    private(set) var placeholder: SetlistPlayback?
    var placeholderTitle: String? { placeholder?.placeholderTitle }

    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private let store: ScoreStore
    @ObservationIgnored private let pageSavers: PageSavers
    @ObservationIgnored private let shell: ShellModel
    // A reused tab can start a second flip before the previous preview returns.
    @ObservationIgnored private var flipTargets: [ReaderModel.ID: ReaderModel.ID] = [:]
    @ObservationIgnored private var preloaded: [Int64: (sha256: String, renderer: PageRenderer)] = [:]
    @ObservationIgnored private var preloadPlan: [Int64: String] = [:]
    @ObservationIgnored private var preloadTask: Task<Void, Never>?

    init(store: ScoreStore, pageSavers: PageSavers, shell: ShellModel, library: LibraryModel) {
        self.library = library
        self.store = store
        self.pageSavers = pageSavers
        self.shell = shell
    }

    var active: ReaderModel? { placeholder == nil ? tabs.first { $0.id == activeID } : nil }
    var editingAnnotations: AnnotationModel? {
        guard let annotations = active?.annotations, annotations.isEditing else { return nil }
        return annotations
    }

    var tiledAnnotations: AnnotationModel? {
        shell.dockedWidth > 0 ? editingAnnotations : nil
    }

    var tiledPreset: AnnotationPreset? {
        guard let id = shell.annotationPaletteID else { return nil }
        return tiledAnnotations?.presets.first { $0.id == id && ($0.kind == .stamp || $0.kind == .arc) }
    }
    var isEmpty: Bool { tabs.isEmpty && placeholder == nil }

    // Page editors read the active tab as their save target.
    @ObservationIgnored private var pendingLibraryChange = false
    private var canNavigate: Bool { shell.panels.panel?.isPageEditor != true }

    @discardableResult
    func showPlaceholder(_ cursor: SetlistPlayback) -> Bool {
        guard canNavigate, cursor.placeholderTitle != nil,
              active?.annotations?.finishEditing(saving: true) != false else { return false }
        if let activeID { flipTargets[activeID] = nil }
        shell.showsScoreOptions = false
        placeholder = cursor
        rememberSelection()
        preload()
        onNavigation()
        return true
    }

    @ObservationIgnored var focusedTabs: () -> TabsModel? = { nil }

    /// Explicit selections need a position even when the reader never turns.
    /// An implicit restore must not replace a turn still queued for that entry.
    func rememberSelection(savePosition: Bool = true) {
        // An empty window can gain focus before the library has loaded.
        guard !isEmpty else { return }
        record(savePosition ? active?.lastPosition : nil, opening: true)
    }

    private var currentSetlist: SetlistPlayback? { placeholder ?? active?.queue.setlistPlayback }

    private func rememberSetlist() {
        SetlistResumeFile.local.save(currentSetlist.flatMap { playback in
            let id = playback.setlistID
            guard let list = library.setlists.first(where: { $0.id == id }) else { return nil }
            return SetlistResume(playback, list: list, libraryID: library.membership.activeID,
                                 itemCount: library.unsortedItems(in: id).count)
        })
    }

    private func record(_ position: LastPosition?, opening: Bool) {
        guard let focused = focusedTabs() else { return }
        if opening && focused === self {
            rememberSetlist()
            active?.pageSaver?.markOpened(at: position)
        } else if let position, let saver = active?.pageSaver {
            // A delayed turn from another scene can save its own entry,
            // but cannot replace the foreground reader's position.
            guard focused === self || focused.active?.pageSaver !== saver else { return }
            saver.schedule(position)
        }
    }

    /// A Page occurrence uses its parent's saved page. An Item has its own.
    /// Never substitute a different occurrence of the same score.
    func restoredSetlist(last: Score?) -> SetlistPlayback? {
        guard let saved = SetlistResumeFile.local.read(),
              let list = library.setlists.first(where: { $0.id == saved.setlistID }) else { return nil }
        let items = saved.order == nil ? library.items(in: list.id) : library.unsortedItems(in: list.id)
        guard let cursor = saved.resolve(list: list, libraryID: library.membership.activeID,
                                         items: items, scores: library.scoresByID) else { return nil }
        if let queue = cursor.scoreQueue {
            guard let target = readerTarget(queue.current), target.id == last?.id else { return nil }
        }
        return cursor
    }

    func isCurrent(_ score: Score?, in row: SetlistItem? = nil) -> Bool {
        if let placeholder { return row.map(placeholder.highlights) ?? false }
        guard let score, score.id != nil, row == nil || row?.id != nil else { return false }
        return active?.queue.highlights(score, setlistItemID: row?.id) == true
    }

    private enum Destination {
        case pause(SetlistPlayback)
        case score(PlaybackQueue<Score>, entry: Score, target: Score)

        var title: String {
            switch self {
            case .pause(let cursor): cursor.title
            case .score(_, let entry, _): entry.title
            }
        }
    }

    private func adjacent(_ direction: TurnDirection) -> Destination? {
        let offset = direction == .next ? 1 : -1
        let queue: PlaybackQueue<Score>
        if let current = currentSetlist {
            guard let next = current.moved(by: offset) else { return nil }
            guard let scores = next.scoreQueue else { return .pause(next) }
            queue = scores
        } else {
            guard let next = active?.queue.moved(by: offset) else { return nil }
            queue = next
        }
        // Keep the displayed order, but use the same live destination for
        // Up Next, menu availability and the actual turn.
        guard let entry = currentEntry(queue.current), let target = readerTarget(entry) else { return nil }
        return .score(queue, entry: entry, target: target)
    }

    var upNextTitle: String? { adjacent(.next)?.title }

    func canAdvance(_ direction: TurnDirection) -> Bool {
        canNavigate && !shell.audioFlipLocked && adjacent(direction) != nil
    }

    func advance(_ direction: TurnDirection) {
        guard canAdvance(direction), move(direction, throughPageEdge: false) else { return }
        shell.controlsVisible = false
    }

    func turnPlaceholder(_ direction: TurnDirection) {
        guard placeholder != nil, !shell.audioFlipLocked else { return }
        _ = move(direction, throughPageEdge: true)
    }

    private func move(_ direction: TurnDirection, throughPageEdge: Bool) -> Bool {
        switch adjacent(direction) {
        case .pause(let cursor): return showPlaceholder(cursor)
        case .score(let queue, let score, let target):
            let page = throughPageEdge && direction == .previous ? max(0, target.pageCount - 1) : score.readerStartPage
            return open(score, queue: queue, startPage: page)
        case nil: return false
        }
    }

    /// A bookmark row and its parent can each be replaced independently.
    /// Allow metadata and range edits only within those same generations.
    func currentEntry(_ entry: Score) -> Score? {
        guard let latest = library.score(id: entry.id), latest.sha256 == entry.sha256,
              latest.addedAt == entry.addedAt, latest.documentID == entry.documentID,
              latest.documentAddedAt == entry.documentAddedAt, latest.bookmarkID == entry.bookmarkID,
              latest.isItemBookmark == entry.isItemBookmark else { return nil }
        return latest
    }

    /// A Page bookmark opens the entire parent at its destination. Keep the
    /// bookmark in the queue so its own setlist occurrence stays selected.
    private func readerTarget(_ entry: Score) -> Score? {
        entry.isBookmark && !entry.isItemBookmark ? library.document(for: entry) : entry
    }

    @discardableResult
    func open(_ requested: Score, queue playback: PlaybackQueue<Score>? = nil, inNewTab: Bool = false, startPage requestedPage: Int? = nil) -> Bool {
        guard canNavigate, let score = readerTarget(requested),
              active?.annotations?.finishEditing(saving: true) != false else { return false }
        let startPage = requestedPage ?? (requested.id != score.id ? requested.documentOffset : nil)
        onNavigation()
        placeholder = nil
        let queue = playback ?? PlaybackQueue([], playing: requested)
        // Prefer a tab already showing this occurrence over a different copy of the same PDF.
        let candidates = tabs.filter { $0.score.id == score.id && $0.documentHash == score.sha256 && $0.score.documentAddedAt == score.documentAddedAt }
        let matching = candidates.first { $0.queue.currentSetlistItemID == queue.currentSetlistItemID }
        if !inNewTab, startPage == nil, let existing = matching ?? candidates.first {
            flipTargets[existing.id] = nil
            existing.updateMetadata(score)
            existing.queue = queue
            activeID = existing.id
            rememberSelection()
            return true
        }
        if let current = active, current.documentHash == current.score.sha256 {
            history.append((current.score, current.queue))
        }
        let model = makeModel(score, queue: queue, startPage: startPage)
        if inNewTab || tabs.isEmpty {
            if !tabs.isEmpty { tabHistory.record(model.id) }
            tabs.append(model)
        } else if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            let previous = tabs[index]
            if score.isItemBookmark, !previous.score.isBookmark,
               let document = previous.annotations?.document, document == model.annotations?.document,
               previous.physicalPage == model.physicalPage {
                model.noteSession.continueVisit(to: model.physicalPage, from: previous.noteSession)
            }
            replaceTab(at: index, with: model)
        }
        activeID = model.id
        rememberSelection(savePosition: startPage != nil)
        return true
    }

    func goBack() {
        guard canNavigate, !history.isEmpty, active?.annotations?.finishEditing(saving: true) != false else { return }
        // A rescan can hide a score or replace its bytes under the same row ID.
        while let previous = history.last, currentEntry(previous.score) == nil {
            history.removeLast()
        }
        guard let previous = history.popLast(), let score = library.score(id: previous.score.id) else { return }
        placeholder = nil
        onNavigation()
        let model = makeModel(score, queue: previous.queue, startPage: nil)
        if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            replaceTab(at: index, with: model)
        } else {
            tabs.append(model)
        }
        activeID = model.id
        rememberSelection(savePosition: false)
    }

    func activate(_ id: ReaderModel.ID) {
        guard canNavigate, id != activeID || placeholder != nil, tabs.contains(where: { $0.id == id }),
              active?.annotations?.finishEditing(saving: true) != false else { return }
        placeholder = nil
        activeID = id
        rememberSelection()
        onNavigation()
    }

    private func replaceTab(at index: Int, with model: ReaderModel) {
        tabHistory.replace(tabs[index].id, with: model.id)
        tabs[index] = model
    }

    func closeUserTab(_ id: ReaderModel.ID) {
        if let snapshot = closeForHistory(id) { tabHistory.record(id, closed: snapshot) }
    }

    func undoTab() { replayTab(.undo) }
    func redoTab() { replayTab(.redo) }

    private func replayTab(_ direction: TabHistory<ClosedTab>.Direction) {
        guard canNavigate else { return }
        var changes = tabHistory
        changes.replay(direction, close: closeForHistory) { snapshot in
            guard let entry = currentEntry(snapshot.queue.current), let score = readerTarget(entry),
                  active?.annotations?.finishEditing(saving: true) != false else { return nil }
            let queue = visible(snapshot.queue, playing: entry)
            let model = makeModel(score, queue: queue, startPage: snapshot.page)
            onNavigation()
            placeholder = nil
            tabs.append(model)
            activeID = model.id
            rememberSelection()
            return model.id
        }
        tabHistory = changes
    }

    private func closeForHistory(_ id: ReaderModel.ID) -> ClosedTab? {
        guard tabs.count > 1, canNavigate, let tab = removeTab(id) else { return nil }
        return ClosedTab(queue: tab.queue, page: tab.relativePage)
    }

    /// Library cleanup never creates a user-visible Undo Close Tab action.
    func close(_ id: ReaderModel.ID) {
        if removeTab(id) != nil { tabHistory.forget(id) }
    }

    private func removeTab(_ id: ReaderModel.ID) -> ReaderModel? {
        guard canNavigate || id != activeID else {
            pendingLibraryChange = true
            return nil
        }
        guard let index = tabs.firstIndex(where: { $0.id == id }),
              tabs[index].annotations?.finishEditing(saving: true) != false else { return nil }
        let removed = tabs.remove(at: index)
        onNavigation()
        if activeID == id {
            activeID = index > 0 ? tabs[index - 1].id : tabs.first?.id
            rememberSelection()
        }
        return removed
    }

    func forget(scoreID: Int64?) {
        tabHistory.discardClosed { $0.queue.current.id == scoreID || $0.queue.current.parentScoreID == scoreID }
        history.removeAll { $0.score.id == scoreID || $0.score.parentScoreID == scoreID }
        for tab in tabs where tab.score.id == scoreID || tab.score.parentScoreID == scoreID { close(tab.id) }
    }

    func resumeLibraryChanges() {
        if pendingLibraryChange { libraryDidChange() }
    }

    private func visible(_ queue: PlaybackQueue<Score>, playing score: Score) -> PlaybackQueue<Score> {
        if let playback = queue.setlistPlayback {
            return playback.refreshed(from: library.scoresByID, items: library.setlistItems)?.scoreQueue
                ?? PlaybackQueue([], playing: score)
        }
        return queue.refreshed(playing: score, from: library.scoresByID)
            ?? PlaybackQueue([], playing: score)
    }

    func libraryDidChange() {
        pendingLibraryChange = !canNavigate
        guard canNavigate else { return }
        let hadSetlist = currentSetlist != nil
        placeholder = placeholder?.refreshed(from: library.scoresByID, items: library.setlistItems)
        flipTargets.removeAll()
        tabHistory.discardClosed { currentEntry($0.queue.current) == nil }
        history = history.compactMap { score, queue in
            guard currentEntry(score) != nil else { return nil }
            return (score, visible(queue, playing: score))
        }
        for tab in tabs {
            if currentEntry(tab.score) != nil {
                tab.queue = visible(tab.queue, playing: tab.score)
            } else {
                close(tab.id)
            }
        }
        // An edit may turn the displayed sequence into a custom order, or
        // remove a pause and uncover the previous reader. Keep its cursor
        // without changing recency, page position or the displayed order.
        if hadSetlist, focusedTabs() === self { rememberSetlist() }
        preload()
    }

    /// A restored database can reuse a row ID for an unrelated PDF.
    func resetAfterRestore() {
        SetlistResumeFile.local.save(nil)
        onNavigation()
        flipTargets.removeAll()
        history.removeAll()
        tabHistory = TabHistory()
        tabs.removeAll()
        activeID = nil
        placeholder = nil
    }

    private func flip(_ direction: TurnDirection, snapshot: CGImage?, from model: ReaderModel) -> Bool {
        guard canNavigate, !shell.audioFlipLocked, model.annotations?.isEditing != true else { return false }
        guard flipTargets[model.id] == nil, active === model, let next = adjacent(direction) else { return false }
        if case .pause(let cursor) = next { return showPlaceholder(cursor) }
        guard case .score(let queue, let entry, let target) = next else { return false }
        onNavigation()
        let startPage = direction == .next ? entry.readerStartPage : max(0, target.pageCount - 1)
        let flipped = makeModel(target, queue: queue, startPage: startPage)
        flipTargets[model.id] = flipped.id
        if let snapshot { flipped.incomingTurn = (snapshot, direction) }
        Task {
            await flipped.loaded()
            _ = await flipped.renderer?.preview(index: flipped.currentPage, pixelSize: Self.previewWarmSize)
            guard flipTargets[model.id] == flipped.id else { return }
            flipTargets[model.id] = nil
            // A Page bookmark resolves to a full parent. Checking the parent alone
            // would still accept a deleted or retargeted bookmark after loading.
            guard canNavigate, active === model, !shell.audioFlipLocked, model.annotations?.isEditing != true,
                  flipped.renderer != nil, let current = currentEntry(entry), current.documentRange == entry.documentRange,
                  let latest = readerTarget(current), latest.documentRange == target.documentRange,
                  let index = tabs.firstIndex(where: { $0.id == model.id }) else { return }
            // The pending reader was outside the tab list during metadata updates.
            flipped.updateMetadata(latest)
            replaceTab(at: index, with: flipped)
            activeID = flipped.id
            rememberSelection()
        }
        return true
    }

    private static let previewWarmSize = CGSize(width: 2048, height: 2732)
    private static let wholeQueueLimit = 40

    /// Keep playback occurrences intact. Only the warm renderer cache is per document.
    private func preload() {
        var wanted: [Score] = []
        var plan: [Int64: String] = [:]
        if placeholderTitle == nil, let playback = active?.queue, let index = playback.index {
            let rows = playback.entries
            let positions = rows.count <= Self.wholeQueueLimit
                ? Array(rows.indices) : [index - 1, index + 1].filter(rows.indices.contains)
            for position in positions {
                guard let item = readerTarget(rows[position].item) else { continue }
                guard let id = item.id, id != playback.current.id, plan[id] == nil,
                      let score = library.score(id: id), score.sha256 == item.sha256 else { continue }
                plan[id] = score.sha256
                wanted.append(score)
            }
        }
        guard plan != preloadPlan else { return }
        preloadPlan = plan
        preloaded = preloaded.filter { plan[$0.key] == $0.value.sha256 }
        preloadTask?.cancel()
        preloadTask = nil
        guard wanted.count > preloaded.count else { return }
        let store = store
        preloadTask = Task { [weak self] in
            for target in wanted {
                guard !Task.isCancelled, self != nil else { return }
                guard let id = target.id, self?.preloaded[id] == nil else { continue }
                let renderer = await PageRenderer.load(source: store.documentSource(for: target), documentRange: target.documentRange)
                guard !Task.isCancelled, let self else { return }
                guard let renderer, let latest = library.score(id: id), latest.sha256 == target.sha256 else {
                    preloadPlan[id] = nil
                    continue
                }
                guard let parentID = latest.documentID, latest.documentAddedAt == target.documentAddedAt,
                      renderer.setAdjustments(library.adjustments[parentID] ?? PageAdjustments(),
                                              marginZoom: latest.marginZoom, documentRange: latest.documentRange)
                else { continue }
                preloaded[id] = (target.sha256, renderer)
                _ = await renderer.preview(index: 0, pixelSize: Self.previewWarmSize)
                if !Task.isCancelled, renderer.pageCount > 1 {
                    _ = await renderer.preview(index: renderer.pageCount - 1, pixelSize: Self.previewWarmSize)
                }
            }
        }
    }

    @ObservationIgnored var onNavigation: () -> Void = {}
    @ObservationIgnored var readers: () -> [ReaderModel] = { [] }
    @ObservationIgnored var canAnnotate: (ReaderModel) -> Bool = { _ in true }
    @ObservationIgnored var onPageTurn: () -> Void = {}
    @ObservationIgnored var onAnnotationError: (String) -> Void = { _ in }
    @ObservationIgnored var runExternalButton: (PageButton) -> Void = { _ in }

    private func makeModel(_ score: Score, queue: PlaybackQueue<Score>, startPage: Int?) -> ReaderModel {
        let cached = score.id.flatMap { preloaded.removeValue(forKey: $0) }
        let model = ReaderModel(
            score: score, source: store.documentSource(for: score), queue: queue, startPage: startPage,
            renderer: cached?.sha256 == score.sha256 && cached?.renderer.documentRange == score.documentRange
                ? cached?.renderer : nil)
        // Delayed taps and turn completions can arrive after a tab switch or restore.
        let isActive = { [weak self, weak model] in
            guard let self, let model else { return false }
            return self.activeID == model.id && self.placeholderTitle == nil
        }
        model.attach(storage: ReaderStorage(dbQueue: store.dbQueue))
        if let id = score.id {
            // Each Item remembers its own relative position. Ink uses parent coordinates.
            let entry = AnnotationDocument(scoreID: id, sha256: model.documentHash, addedAt: score.addedAt)
            model.pageSaver = pageSavers.saver(for: entry)
            model.onPageChange = { [weak self] position in
                guard isActive(), let self else { return }
                record(position, opening: false)
                onPageTurn()
            }
        }
        model.onPageEditError = onAnnotationError
        model.otherReaders = { [weak self, weak model] in
            guard let self, let model else { return [] }
            guard let document = model.annotations?.document else { return [] }
            return readers().filter { $0 !== model && $0.annotations?.document == document }
        }
        model.annotations?.onError = onAnnotationError
        model.annotations?.onCommit = { [weak model] snapshot in
            guard let model else { return }
            for tab in model.otherReaders() {
                tab.annotations?.refresh(snapshot)
            }
        }
        model.onToggleControls = { [shell] in if isActive() { shell.toggleControls() } }
        model.onShowDisplayOptions = { [shell] restore in
            if isActive() { shell.showDisplayOptionsFromPage(restoring: restore) }
        }
        model.onAnnotate = { [weak self] reader in
            guard let self, isActive(), canAnnotate(reader) else { return false }
            shell.dismissForReading()
            return true
        }
        model.performExternal = { [weak self] in if isActive() { self?.runExternalButton($0) } }
        model.onFlip = { [weak self, weak model] direction, snapshot in
            guard let self, let model else { return false }
            return flip(direction, snapshot: snapshot, from: model)
        }
        return model
    }
}
