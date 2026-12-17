import SwiftUI
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    let services: AppServices
    var store: ScoreStore { services.store }
    var dropbox: DropboxService { services.dropbox }
    var collections: CollectionsStore { services.collections }
    var library: LibraryModel { services.library }
    var settings: ViewingSettings { services.settings }
    var usage: UsageTracker { services.usage }
    var faceEngine: FaceGestureEngine { services.faceEngine }
    var audio: AudioToolsModel { services.audio }
    var restoringLibrary: Bool { services.restoringLibrary }
    let isSecondaryWindow: Bool
    @ObservationIgnored private var initialRequest: ReaderWindowRequest?
    @ObservationIgnored var windowAction: OpenWindowAction?
    @ObservationIgnored weak var window: UIWindow?
    @ObservationIgnored private(set) var isActive = false

    let shell = ShellModel()
    let scoreImport = ScoreImport()
    let tabs: TabsModel
    var errorMessage: String?
    @ObservationIgnored private var pendingAudioButton: Task<Void, Never>?

    private(set) var didRestoreLastScore = false
    @ObservationIgnored private var pendingLink: LibraryLink?
    @ObservationIgnored private var resolvingLink: UUID?
    @ObservationIgnored private var disconnected = false
    @ObservationIgnored private(set) var navigationGeneration: UInt64 = 0

    init(services: AppServices, request: ReaderWindowRequest?) {
        self.services = services
        initialRequest = request
        isSecondaryWindow = request != nil
        tabs = TabsModel(store: services.store, pageSavers: services.pageSavers, shell: shell, library: services.library)
        if isSecondaryWindow {
            shell.prepareSecondary()
        }
        tabs.onNavigation = { [weak self] in self?.invalidateNavigation() }
        tabs.onPageTurn = { [weak self] in
            guard let self, services.windows.focused === self else { return }
            services.usage.pageTurned()
        }
        tabs.onAnnotationError = { [weak self] in self?.errorMessage = $0 }
        tabs.readers = { [weak services] in services?.readers ?? [] }
        tabs.focusedTabs = { [weak self] in
            guard let self, !self.disconnected else { return nil }
            return self.services.windows.readingOwner?.tabs ?? self.tabs
        }
        tabs.canAnnotate = { [weak self] model in
            guard let self, let id = model.score.documentID else { return false }
            return self.canEdit([id])
        }
        shell.panels.canPresent = { [weak self] target in
            guard let self, !self.restoringLibrary else { return false }
            let ids = self.editTargets(target)
            return ids.isEmpty || self.canEdit(ids)
        }
        let audio = services.audio
        tabs.runExternalButton = { [weak self, audio] button in
            switch button.action {
            case .metronome:
                guard let value = MetronomeButtonValue.read(button.value), let reader = self?.tabs.active else { return }
                audio.toggleMetronome(value) { [weak self, weak reader] in
                    guard let self, let reader, services.windows.focused === self, !restoringLibrary,
                          tabs.active === reader, reader.score.documentID == button.scoreID else { return false }
                    return reader.buttons.contains(button)
                }
            case .tempo: audio.applyTempoButton(button.value)
            case .pitch:
                if let pitch = PitchButtonValue.read(button.value) { audio.togglePitch(pitch) }
            case .goTo:
                guard let self, !self.restoringLibrary else { return }
                guard let destination = ButtonDestination(encoded: button.value),
                      let item = self.library.buttonItem(destination) else {
                    self.errorMessage = "This item is no longer available."
                    return
                }
                if let bookmark = item.bookmark { RecentBookmarks.record(bookmark) }
                if let active = self.tabs.active, active.score.id == item.score.id {
                    guard let page = active.score.physicalPage(forRelativePage: item.page) else { return }
                    active.show(physicalPage: page)
                } else {
                    self.open(item.score, startPage: item.page)
                }
            case .seekAudio, .playAudio: self?.runAudioButton(button)
            case .midi: if let self { MIDITransport.shared.runButton(button, in: self) }
            case .openLink: if let url = URL(string: button.value) { UIApplication.shared.open(url) }
            default: break
            }
        }
    }

    /// Sibling bookmarks share the same editable paper, even though each
    /// entry owns its metadata, reading position and usage.
    private func documentIDs(_ entries: Set<Int64>) -> Set<Int64> {
        Set(entries.map { library.score(id: $0)?.documentID ?? $0 })
    }

    private func editTargets(_ panel: ShellPanel?) -> Set<Int64> {
        switch panel {
        case .metadata(let ids, _): return documentIDs(Set(ids))
        case .bookmark(let draft): return Set([draft.score.documentID].compactMap { $0 })
        default:
            guard panel?.isPageEditor == true, let id = tabs.active?.score.documentID else { return [] }
            return [id]
        }
    }

    /// Read the actual drafts at the point of entry. Inactive scenes still
    /// own edits, and neither a cancelled sheet nor a closed tab needs a lease.
    func canEdit(_ ids: Set<Int64>) -> Bool {
        let documents = documentIDs(ids)
        guard !restoringLibrary, documentIDs(services.removing).isDisjoint(with: documents) else { return false }
        let conflict = services.windows.conflicts(with: self, editing: documents) { other in
            let inking = other.tabs.tabs.compactMap { $0.annotations?.isEditing == true ? $0.score.documentID : nil }
            return other.editTargets(other.shell.panels.panel).union(inking)
        }
        if conflict { errorMessage = "Finish editing this score in the other window first." }
        return !conflict
    }

    func openWindow(_ score: Score, queue: [Score]? = nil, startPage: Int? = nil) {
        let playback = PlaybackQueue(queue ?? FlipScope.browsingQueue(library.scoresByTitle), playing: score)
        openWindow(score, playback: playback, startPage: startPage)
    }

    func openWindow(_ score: Score, playback: PlaybackQueue<Score>, startPage: Int? = nil) {
        guard !restoringLibrary, score.id == playback.current.id, let windowAction,
              UIApplication.shared.supportsMultipleScenes,
              let request = ReaderWindowRequest(playback, startPage: startPage) else {
            errorMessage = "This score cannot be opened in a new window."
            return
        }
        windowAction(value: request)
    }

    func closeWindow() {
        guard let session = window?.windowScene?.session, saveWindow() else { return }
        invalidateNavigation()
        UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { [weak self] error in
            Task { @MainActor in self?.report(error) }
        }
    }

    @discardableResult
    private func saveWindow() -> Bool {
        return tabs.active?.annotations?.finishEditing(saving: true) != false
    }

    func phaseChanged(_ phase: ScenePhase) {
        guard !disconnected else { return }
        isActive = phase == .active
        if phase == .background {
            if SettingsKeys.savesAnnotationsAutomatically {
                saveWindow()
            } else {
                // Keep the current page editable across an app switch. A private
                // recovery draft protects it if iPadOS later evicts the scene.
                do { try tabs.active?.annotations?.preserveDisconnectedDraft() }
                catch { report(error) }
            }
        }
        services.update(self, active: isActive)
        resumePendingLink()
    }

    func disconnect() {
        disconnected = true
        invalidateNavigation()
        if !SettingsKeys.savesAnnotationsAutomatically || !saveWindow() {
            do { try tabs.active?.annotations?.preserveDisconnectedDraft() }
            catch {
                DebugLog.write("Could not preserve annotation draft: \(error.localizedDescription)")
                services.windows.all.first { $0 !== self }?.report(error)
            }
        }
        scoreImport.cancel()
        pendingAudioButton?.cancel()
        isActive = false
        services.update(self, active: false, disconnect: true)
        windowAction = nil
        window = nil
    }

    private func runAudioButton(_ button: PageButton) {
        pendingAudioButton?.cancel()
        guard let player = shell.linkedTrack, let value = AudioButtonValue(encoded: button.value),
              value.time >= 0, value.delay >= 0 else { return }
        if button.action == .seekAudio {
            player.seek(Double(value.time))
        } else if player.playing {
            player.pause()
        } else {
            pendingAudioButton = Task { [weak self, weak player] in
                if value.delay > 0 { try? await Task.sleep(for: .seconds(value.delay)) }
                guard !Task.isCancelled, let self, let player, self.shell.linkedTrack === player,
                      self.tabs.active?.score.documentID == button.scoreID, !player.playing else { return }
                if value.time > 0 { player.seek(Double(value.time)) }
                player.play()
            }
        }
    }

    func perform(_ action: ShortcutAction, fromGesture: Bool = false) {
        guard !restoringLibrary else { return }
        let active = tabs.active
        switch action {
        case .scores: shell.present(.scores)
        case .bookmarks: shell.present(.bookmarks)
        case .setlists: shell.present(.setlists)
        case .search: shell.present(.search)
        case .tools: shell.present(.tools)
        case .goBack: tabs.goBack()
        case .filters: shell.present(.filters)
        case .refresh: Task { await rescan() }
        case .importScores: shell.showingImporter = true
        case .share, .printScore:
            if let active, active.annotations?.finishEditing(saving: true) != false {
                shell.showShare(.score(active.score), printing: action == .printScore)
            }
        case .showInLibrary:
            showCurrentItem()
        case .closeScore, .closeTab:
            guard shell.sheet == nil, !shell.showingImporter, active?.annotations?.isEditing != true else { return }
            if shell.panels.sharing != nil { shell.dismissPanel() }
            else if shell.panels.panel != nil { return }
            else if shell.showsDisplayOptions { shell.showsDisplayOptions = false }
            else if shell.menu != nil || shell.showsScoreOptions { shell.dismissMenu() }
            else if action == .closeTab {
                if let active { tabs.closeUserTab(active.id) }
            } else if shell.controlsVisible { shell.toggleControls() }
        case .nowPlaying: shell.sheet = .nowPlaying
        case .playAudio: shell.linkedTrack?.play()
        case .pauseAudio: shell.linkedTrack?.pause()
        case .rewindAudio: shell.linkedTrack?.seek(0)
        case .metadata: if let active { shell.showMetadata(for: [active.score]) }
        case .annotate where active != nil: shell.request(.annotate)
        case .newBookmark:
            if let active, let document = library.document(for: active.score) {
                if fromGesture {
                    shell.bookmarksMenu.segment = .bookmarks
                    shell.present(.bookmarks)
                }
                let draft = BookmarkDraft(score: document, pageCount: document.pageCount, page: active.physicalPage)
                shell.present(.bookmark(draft), keepingMenu: fromGesture)
            }
        case .record: shell.present(.tool(.record))
        case .newTab:
            if let active, tabs.open(active.score, queue: active.queue, inNewTab: true, startPage: active.relativePage) {
                shell.controlsVisible = true
            }
        case .previousTab: activateTab(offset: -1)
        case .nextTab: activateTab(offset: 1)
        case .toggleMetronome: audio.toggleMetronome()
        case .pitch: showUtility(.pitch)
        case .tuner: showUtility(.tuner)
        case .piano: shell.present(.tool(.piano))
        case .perform: settings.performanceMode.toggle()
        case .cue: shell.present(.tool(.cue))
        case .links where active != nil: shell.present(.tool(.links))
        case .buttons where active != nil: shell.present(.tool(.buttons))
        case .rearrange where active != nil: shell.present(.tool(.rearrange))
        case .crop where active != nil: shell.present(.tool(.crop))
        case .notes, .reflow:
            guard action.isAvailable, let active, active.score.id != nil, active.annotations?.isEditing != true,
                  !shell.panels.isPresented, shell.sheet == nil, !shell.showingImporter else { return }
            shell.showsDisplayOptions = false
            shell.present(action == .notes ? .tool(.notes) : .reflow)
        default: break
        }
    }

    private func activateTab(offset: Int) {
        guard tabs.tabs.count > 1, let index = tabs.tabs.firstIndex(where: { $0.id == tabs.activeID }) else { return }
        let count = tabs.tabs.count
        tabs.activate(tabs.tabs[(index + offset + count) % count].id)
    }

    func showUtility(_ utility: AudioUtility) {
        audio.utility = utility
        shell.present(.audio)
    }

    private func report(_ error: Error) {
        DebugLog.write("error: \(error.localizedDescription)")
        errorMessage = error.localizedDescription
    }

    func rescan() async {
        guard !restoringLibrary else { return }
        do {
            try await store.rescan()
            services.initialScanComplete = true
            restoreLastScoreIfNeeded()
        } catch {
            if tabs.isEmpty { shell.controlsVisible = true }
            report(error)
        }
    }

    func restoreLastScoreIfNeeded() {
        guard !disconnected, !restoringLibrary, !scoreImport.running else { return }
        if pendingLink != nil {
            resumePendingLink()
            return
        }
        guard services.initialScanComplete, !didRestoreLastScore, library.hasLoaded else { return }
        didRestoreLastScore = true
        defer {
            initialRequest = nil
            if tabs.isEmpty { shell.controlsVisible = true }
        }
        guard tabs.isEmpty else { return }
        if let request = initialRequest {
            guard let queue = request.resolve(in: library.scoresByID, items: library.setlistItems) else {
                errorMessage = "This score is no longer available."
                return
            }
            open(queue.current, playback: queue, startPage: request.startPage)
            shell.controlsVisible = true
            return
        }
        let last = library.scores.lazy.filter { $0.lastOpenedAt != nil }.max {
            ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast)
        }
        if let cursor = tabs.restoredSetlist(last: last) {
            if let queue = cursor.scoreQueue, let last {
                open(last, playback: queue)
            } else {
                openPlaceholder(cursor)
            }
        } else if let last {
            open(last)
        }
    }

    private func invalidateNavigation() {
        navigationGeneration &+= 1
        pendingLink = nil
        resolvingLink = nil
    }

    var blocksExternalNavigation: Bool {
        shell.panels.isPresented || shell.sheet != nil || shell.showingImporter ||
        shell.showsDisplayOptions || shell.showsScoreOptions || shell.menus.overlay != nil ||
        (shell.menu != nil && shell.dockedWidth == 0) || tabs.active?.annotations?.isEditing == true
    }

    private var canResolveLink: Bool {
        isActive && !disconnected && !restoringLibrary && !scoreImport.running && !blocksExternalNavigation
    }

    func open(externalURL url: URL) async {
        guard !disconnected, !restoringLibrary else { return }
        if url.isFileURL {
            invalidateNavigation()
            scoreImport.receive([url], in: self)
            return
        }
        guard let link = LibraryLink(url) else { return }
        invalidateNavigation()
        pendingLink = link
        resumePendingLink()
    }

    /// Keep the intent in its receiving scene. Resolve afresh after a sheet or
    /// inactivity, since the queue and library can change while it is hidden.
    func resumePendingLink() {
        guard let link = pendingLink else { return }
        guard canResolveLink else {
            resolvingLink = nil
            return
        }
        guard resolvingLink == nil else { return }
        let request = UUID()
        resolvingLink = request
        let queue = tabs.active?.queue
        Task { [weak self, store] in
            guard self?.resolvingLink == request else { return }
            let result: Result<LibraryLink.Destination?, Error>
            do { result = .success(try await store.resolve(link, currentQueue: queue)) }
            catch { result = .failure(error) }
            guard let self, resolvingLink == request else { return }
            resolvingLink = nil
            guard canResolveLink else { return }
            pendingLink = nil
            switch result {
            case .success(.score(let score, let items)):
                if let items { open(score, playback: items) }
                else { open(score) }
            case .success(.placeholder(let cursor)):
                openPlaceholder(cursor)
            case .success(nil):
                restoreLastScoreIfNeeded()
                return
            case .failure(let error):
                report(error)
                restoreLastScoreIfNeeded()
                return
            }
            didRestoreLastScore = true
            initialRequest = nil
        }
    }

    func delete(_ score: Score) async {
        await moveToTrash([score])
    }

    func finishEdits(to scores: [Score]) async throws {
        let documents = Set(scores.compactMap(\.documentID))
        let affected = services.readers.filter { $0.score.documentID.map(documents.contains) == true }
        var entries = documents.union(scores.compactMap(\.id))
        for tab in affected {
            if let id = tab.score.id { entries.insert(id) }
            guard tab.annotations?.finishEditing(saving: true) != false else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Changes could not be saved. The selected scores were kept."
                ])
            }
        }
        // A pending writer can outlive its tab. Drain by entry ID, including
        // closed bookmarks whose parent is being removed or restored.
        for (id, score) in library.scoresByID where score.parentScoreID.map(documents.contains) == true {
            entries.insert(id)
        }
        await services.pageSavers.drain(scoreIDs: entries)
    }

    var hasScoreDraft: Bool { !editTargets(shell.panels.panel).isEmpty }

    func restoreLibrary(_ backup: BackupFile) async throws {
        try services.libraryAccess.beginRestore(removing: !services.removing.isEmpty, windows: services.windows.all)
        defer { services.libraryAccess.endRestore() }
        for app in services.windows.all { app.invalidateNavigation() }
        try await finishEdits(to: services.readers.map(\.score))
        await dropbox.pauseForRestore()
        defer { dropbox.resumeAfterRestore() }
        await usage.stopAndDrain()
        try await services.pageSavers.replacingLibrary {
            try await BackupStore.shared.restore(backup, into: store)
        }
        for app in services.windows.all {
            app.initialRequest = nil
            app.didRestoreLastScore = true
            app.tabs.resetAfterRestore()
            app.shell.setlistsMenu.path = []
            app.shell.setlistsMenu.clipboard = []
            app.shell.setlistsMenu.copiedSetlist = nil
            if app !== self {
                app.shell.dismissMenu()
                app.shell.sheet = nil
                app.shell.panels.panel = nil
                app.shell.panels.sharing = nil
            }
        }
        await dropbox.reloadState()
        usage.refresh()
    }

    func open(_ score: Score, queue: [Score]? = nil, inNewTab: Bool = false, startPage: Int? = nil) {
        let playback = PlaybackQueue(queue ?? FlipScope.browsingQueue(library.scoresByTitle), playing: score)
        open(score, playback: playback, inNewTab: inNewTab, startPage: startPage)
    }

    func open(_ score: Score, playback: PlaybackQueue<Score>, inNewTab: Bool = false, startPage: Int? = nil) {
        DebugLog.write("open score \(score.title)")
        let hasReader = tabs.active != nil
        guard !disconnected, !restoringLibrary,
              tabs.open(score, queue: playback, inNewTab: inNewTab, startPage: startPage) else { return }
        shell.dismissForReading()
        shell.hideControlsAfterNavigation(animated: hasReader)
    }

    func openPlaceholder(_ cursor: SetlistPlayback) {
        let hasReader = !tabs.isEmpty
        guard !disconnected, !restoringLibrary, tabs.showPlaceholder(cursor) else { return }
        shell.dismissForReading()
        shell.hideControlsAfterNavigation(animated: hasReader)
    }
}
