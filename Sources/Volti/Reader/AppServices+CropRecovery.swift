import Foundation
import GRDB

extension AppServices {
    func restoreCropBackup(_ backup: CropBackup, keepBoth: Bool, from app: AppModel) async throws {
        let id = backup.scoreID
        guard let score = library.score(id: id), score.sha256 == backup.sha256,
              app.canEdit([id]) else { throw ReaderStorage.Conflict.score }
        removing.insert(id)
        defer { removing.remove(id) }
        try await app.finishEdits(to: [score])
        try await store.restoreCropBackup(backup, keepBoth: keepBoth)
        try refreshReaders(after: backup, addedAt: score.addedAt)
    }

    private func refreshReaders(after backup: CropBackup, addedAt: Date) throws {
        let id = backup.scoreID

        // A reader can finish opening while Keep Both stages its copy. Fetch
        // and publish synchronously on the same actor as ordinary page edits.
        let document = AnnotationDocument(scoreID: id, sha256: backup.sha256, addedAt: addedAt)
        let targets = readers.filter { $0.annotations?.document == document }
        guard !targets.isEmpty else { return }
        let pages = try store.dbQueue.read { db in try ReaderStorage.Pages(db, scoreID: id) }
        for reader in targets { reader.accept(pages) }
    }
}
