import GRDB
import Observation
import SwiftUI

/// Process lifetime. Opening a window never reopens SQLite, starts another
/// observer, or transfers ownership of the global audio and input callbacks.
@MainActor
@Observable
final class AppServices {
    let store: ScoreStore
    let pageSavers: PageSavers
    let dropbox: DropboxService
    let collections: CollectionsStore
    private let sidecar: LibrarySidecar
    let library = LibraryModel()
    let settings = ViewingSettings()
    let usage: UsageTracker
    let faceEngine = FaceGestureEngine()
    let audio = AudioToolsModel()
    let windows = WindowSessions<AppModel>()
    @ObservationIgnored var removing = Set<Int64>()
    let libraryAccess = LibraryAccess()
    var restoringLibrary: Bool { libraryAccess.restoring }
    var initialScanComplete = false
    @ObservationIgnored private var activeReader: UUID?
    @ObservationIgnored private var activePage: Int?

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let queue: DatabaseQueue
        do {
            queue = try AppDatabase.makeShared()
        } catch {
            fatalError("Cannot open database: \(error)")
        }
        store = ScoreStore(dbQueue: queue, documentsURL: documents)
        pageSavers = PageSavers { [store] update, document in
            do { try await store.saveReadingState(update, for: document) }
            catch { DebugLog.write("Could not save reading position: \(error.localizedDescription)") }
        }
        dropbox = DropboxService(store: store)
        collections = CollectionsStore(dbQueue: queue)
        usage = UsageTracker(store: UsageStore(dbQueue: queue))
        sidecar = LibrarySidecar(dbQueue: queue, documentsURL: documents)
        Task { [sidecar] in await sidecar.start() }
        Task { [library] in await library.observe(queue) }

        faceEngine.onTurn = { [weak self] direction in
            guard let self, !restoringLibrary else { return }
            windows.focused?.tabs.active?.turn(direction)
        }
        audio.onAutoturn = { [weak self] event in
            guard let self, !restoringLibrary else { return }
            windows.focused?.tabs.active?.autoturn(event)
        }
        audio.saveTempo = { [weak self, store] id, tempo in
            guard let (app, score) = self?.activeAudioScore(id) else { return }
            Task {
                do { try await store.updateTempo(tempo, for: score) }
                catch { app.errorMessage = error.localizedDescription }
            }
        }
        audio.savePitch = { [weak self, store] id, setting in
            guard let (app, score) = self?.activeAudioScore(id) else { return }
            do { try store.updatePitchSetting(setting, for: score) }
            catch { app.errorMessage = error.localizedDescription }
        }
        #if VOLTI_REMOTE
        RemoteControl.start(windows: windows)
        #endif
    }

    private func activeAudioScore(_ id: Int64) -> (AppModel, Score)? {
        guard !restoringLibrary, let app = windows.focused,
              let reader = app.tabs.active, reader.id == activeReader, reader.score.id == id else { return nil }
        // Verify the loaded document. Reader metadata may already
        // have refreshed to a replacement with the same library row ID.
        let score = reader.score
        guard let documentID = score.documentID, !removing.contains(id), !removing.contains(documentID),
              reader.annotations?.document == AnnotationDocument(
                scoreID: documentID, sha256: score.sha256, addedAt: score.documentAddedAt) else { return nil }
        return (app, score)
    }

    var readers: [ReaderModel] { windows.all.flatMap { $0.tabs.tabs } }

    /// Multiple scenes may be active. Global foreground work runs only
    /// on transitions between zero active scenes and at least one.
    func update(_ app: AppModel, active: Bool, disconnect: Bool = false) {
        let previous = windows.focused
        let wasActive = previous != nil
        if disconnect { windows.remove(app) }
        else { windows.update(app, active: active) }
        if let focused = windows.focused, previous !== focused, !restoringLibrary {
            focused.tabs.rememberSelection()
        }
        if !wasActive, let focused = windows.focused {
            dropbox.appDidBecomeActive()
            Task { await focused.rescan() }
        } else if wasActive && windows.focused == nil {
            audio.stopPitch()
            dropbox.appDidResignActive()
        }
        refreshReaderState()
    }

    func refreshReaderState() {
        let reader = restoringLibrary ? nil : windows.focused?.tabs.active
        // Backgrounding the last scene must not reset a playing metronome.
        if windows.focused != nil {
            let changedReader = reader?.id != activeReader
            if changedReader {
                activeReader = reader?.id
                audio.useScore(library.score(id: reader?.score.id) ?? reader?.score)
            }
            // Loading a page's beat count resets the live autoturn counter.
            let page = reader?.relativePage
            if changedReader || activePage != page {
                activePage = page
                audio.usePage(scoreID: reader?.score.id, page: activePage ?? 0)
            }
        }
        usage.sync(scoreID: reader?.score.id, reading: reader != nil)
        faceEngine.setReaderVisible(reader != nil)
        UIApplication.shared.isIdleTimerDisabled = reader != nil && settings.keepAwake
    }
}
