import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    let store: ScoreStore
    let dropbox: DropboxService
    let faceEngine = FaceGestureEngine()
    var scoreToOpen: Score?
    var errorMessage: String?

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        do {
            store = ScoreStore(dbQueue: try AppDatabase.makeShared(), documentsURL: documents)
            dropbox = DropboxService(store: store)
        } catch {
            fatalError("Cannot open database: \(error)")
        }
    }

    func rescan() async {
        do { try await store.rescan() } catch { errorMessage = error.localizedDescription }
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
            errorMessage = error.localizedDescription
            return []
        }
    }

    func importCopiedFiles(named filenames: [String]) async {
        do { _ = try await store.registerImported(filenames: filenames) } catch { errorMessage = error.localizedDescription }
    }

    func delete(_ score: Score) async {
        do { try await store.delete(score) } catch { errorMessage = error.localizedDescription }
    }

    func open(_ score: Score) {
        scoreToOpen = score
        Task { try? await store.markOpened(score) }
    }
}
