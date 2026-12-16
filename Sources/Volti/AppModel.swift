import SwiftUI
import GRDB
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    let store: ScoreStore
    let dropbox: DropboxService
    let collections: CollectionsStore
    let sidecar: LibrarySidecar
    let library = LibraryModel()
    let settings = ViewingSettings()
    let shell = ShellModel()
    let tabs: TabsModel
    let usage: UsageTracker
    let faceEngine = FaceGestureEngine()
    let audio = AudioToolsModel()
    var errorMessage: String?

    @ObservationIgnored private var didRestoreLastScore = false

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let queue: DatabaseQueue
        do {
            queue = try AppDatabase.makeShared()
        } catch {
            fatalError("Cannot open database: \(error)")
        }
        store = ScoreStore(dbQueue: queue, documentsURL: documents)
        dropbox = DropboxService(store: store)
        collections = CollectionsStore(dbQueue: queue)
        sidecar = LibrarySidecar(dbQueue: queue, documentsURL: documents)
        tabs = TabsModel(store: store, shell: shell, library: library)
        usage = UsageTracker(store: UsageStore(dbQueue: queue))
        ShortcutCenter.shared.shellHandler = { [weak self] action in self?.perform(action) }
        tabs.onPageTurn = { [weak usage] in usage?.pageTurned() }
        tabs.onAnnotationError = { [weak self] in self?.errorMessage = $0 }
        faceEngine.onTurn = { [weak tabs] direction in tabs?.active?.turn(direction) }
        tabs.runExternalButton = { [audio] button in
            switch button.action {
            case .metronome: audio.mode = audio.mode == .off ? .both : .off
            case .tempo: if let bpm = Double(button.value) { audio.tempo = min(AudioToolsModel.tempoRange.upperBound, max(AudioToolsModel.tempoRange.lowerBound, bpm)) }
            case .pitch: audio.togglePitch()
            case .openLink: if let url = URL(string: button.value) { UIApplication.shared.open(url) }
            default: break
            }
        }
        audio.saveTempo = { [weak self, store] id, tempo in
            Task {
                do { try await store.updateTempo(tempo, for: id) }
                catch { self?.report(error) }
            }
        }
        audio.onAutoturn = { [weak tabs] event in tabs?.active?.autoturn(event) }
        Task { [sidecar] in await sidecar.start() }
    }

    func perform(_ action: ShortcutAction) {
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
        case .share:
            if let active, active.annotations?.finishEditing(saving: true) != false { shell.present(.share(active.score)) }
        case .showInLibrary:
            shell.scoresMenu.segment = .allScores
            shell.scoresMenu.path = NavigationPath()
            shell.present(.scores)
        case .closeScore, .closeTab:
            // Escape belongs to the frontmost surface. Never close the reader under a draft.
            guard shell.panels.panel == nil, shell.sheet == nil, !shell.showingImporter,
                  active?.annotations?.isEditing != true else { return }
            if shell.showsDisplayOptions { shell.showsDisplayOptions = false }
            else if shell.menu != nil || shell.showsScoreOptions { shell.dismissMenu() }
            else if let active { tabs.close(active.id) }
        case .nowPlaying: shell.sheet = .nowPlaying
        case .playAudio: shell.linkedTrack?.play()
        case .pauseAudio: shell.linkedTrack?.pause()
        case .rewindAudio: shell.linkedTrack?.seek(0)
        case .metadata: if let active { shell.showMetadata(for: [active.score]) }
        case .annotate where active != nil: shell.request(.annotate)
        case .newBookmark:
            if let active {
                shell.present(.bookmark(BookmarkDraft(score: active.score, pageCount: active.physicalPageCount, page: active.physicalPage)))
            }
        case .record: shell.present(.tool(.record))
        case .newTab:
            if let active { tabs.open(active.score, queue: active.queue.items, position: active.queue.index, inNewTab: true, startPage: active.currentPage) }
        case .previousTab: activateTab(offset: -1)
        case .nextTab: activateTab(offset: 1)
        case .toggleMetronome: audio.mode = audio.mode == .off ? .both : .off
        case .pitch: showUtility(.pitch)
        case .tuner: showUtility(.tuner)
        case .piano: shell.present(.tool(.piano))
        case .perform: settings.performanceMode.toggle()
        case .cue: shell.present(.tool(.cue))
        case .links where active != nil: shell.present(.tool(.links))
        case .buttons where active != nil: shell.present(.tool(.buttons))
        case .rearrange where active != nil: shell.present(.tool(.rearrange))
        case .crop where active != nil: shell.present(.tool(.crop))
        default: break
        }
    }

    private func activateTab(offset: Int) {
        guard tabs.tabs.count > 1, let index = tabs.tabs.firstIndex(where: { $0.id == tabs.activeID }) else { return }
        let count = tabs.tabs.count
        tabs.activate(tabs.tabs[(index + offset + count) % count].id)
    }

    private func showUtility(_ utility: AudioUtility) {
        audio.utility = utility
        shell.present(.audio)
    }

    private func report(_ error: Error) {
        DebugLog.write("error: \(error.localizedDescription)")
        errorMessage = error.localizedDescription
    }

    func observeLibrary() async {
        await library.observe(store.dbQueue)
    }

    func rescan() async {
        do { try await store.rescan() } catch { report(error) }
    }

    func restoreLastScoreIfNeeded() {
        guard !didRestoreLastScore, library.hasLoaded else { return }
        didRestoreLastScore = true
        guard tabs.isEmpty,
              let last = library.scores.filter({ $0.lastOpenedAt != nil }).max(by: { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) })
        else { return }
        open(last)
    }

    func open(externalURL url: URL) async {
        guard url.isFileURL else { return }
        let imported = await importFiles([url])
        if let first = imported.first { open(first) }
    }

    @discardableResult
    func importFiles(_ urls: [URL]) async -> [Score] {
        let filenames = store.copyIntoDocuments(urls)
        do {
            return try await store.registerImported(filenames: filenames)
        } catch {
            report(error)
            return []
        }
    }

    func importCopiedFiles(named filenames: [String]) async {
        do { _ = try await store.registerImported(filenames: filenames) } catch { report(error) }
    }

    func delete(_ score: Score) async {
        tabs.forget(scoreID: score.id)
        do { try await store.moveToTrash(score) } catch { report(error) }
    }

    func open(_ score: Score, queue: [Score]? = nil, position: Int? = nil, inNewTab: Bool = false, startPage: Int? = nil) {
        DebugLog.write("open score \(score.title)")
        let hasReader = tabs.active != nil
        if !hasReader { shell.controlsVisible = false }
        tabs.open(score, queue: queue ?? FlipScope.browsingQueue(library.scoresByTitle), position: position, inNewTab: inNewTab, startPage: startPage)
        shell.dismissMenu()
        if hasReader { withAnimation(Motion.chrome) { shell.controlsVisible = false } }
    }
}
