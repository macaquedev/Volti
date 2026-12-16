import Foundation
import GRDB

func checkTrash() async throws {
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let names = ["A.pdf", "B.pdf", "C.pdf"]
    for name in names {
        try Data(name.utf8).write(to: folder.appendingPathComponent(name))
    }
    let batch = try await store.registerImported(filenames: names)
    let first = batch[0]
    let id = first.id!
    try await queue.write { db in
        // A new link since selection must be honored, including on rollback.
        try db.execute(sql: """
            UPDATE score SET dropboxAccountID = 'account', dropboxFileID = filename;
            INSERT INTO annotationLayer(scoreID, page, name, createdAt)
                VALUES (?, 0, 'Keep', CURRENT_TIMESTAMP)
            """, arguments: [id])
    }

    func expectRejected(_ selection: [Score]) async throws {
        do {
            try await store.moveToTrash(selection)
            preconditionFailure("Stale or incomplete selection was trashed")
        } catch is CocoaError {}
    }

    func unchanged() async throws {
        for name in names {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            precondition(bytes == Data(name.utf8))
        }
        try await queue.read { db in
            let current = try Score.available.order(Column("filename")).fetchAll(db)
            precondition(current.map(\.id) == batch.map(\.id) && current.map(\.filename) == names)
            let dismissed = try DropboxDismissal.fetchCount(db)
            precondition(dismissed == 0)
        }
        if manager.fileExists(atPath: store.trashURL.path) {
            let files = try manager.contentsOfDirectory(atPath: store.trashURL.path)
            precondition(files.isEmpty)
        }
    }

    try await expectRejected([first, first])
    let url = store.fileURL(for: first)
    try manager.removeItem(at: url)
    do {
        try await store.moveToTrash(first)
        preconditionFailure("A missing PDF must not mark the score deleted")
    } catch is CocoaError {}
    try Data("Z.pdf".utf8).write(to: url)
    try await expectRejected([first])
    try Data(first.filename.utf8).write(to: url)
    for mutation in ["filename = 'Renamed.pdf'", "sha256 = 'different'", "missingFilename = 'A.pdf'",
                     "legacyPDFLength = 1", "deletedAt = CURRENT_TIMESTAMP"] {
        try await queue.write { db in
            try db.execute(sql: "UPDATE score SET \(mutation) WHERE id = ?", arguments: [id])
        }
        try await expectRejected(batch)
        try await queue.write { db in
            try db.execute(sql: """
                UPDATE score SET filename = ?, sha256 = ?, missingFilename = NULL,
                    legacyPDFLength = NULL, deletedAt = NULL WHERE id = ?
                """, arguments: [first.filename, first.sha256, id])
        }
    }
    try await unchanged()
    print("PASS: missing, replaced, renamed, hidden, revised, deleted and repeated score identities rejected")

    // The second move must fail after the first file has left Documents.
    try manager.createDirectory(at: store.trashURL, withIntermediateDirectories: true)
    let collision = store.trashURL.appendingPathComponent("\(batch[1].id!)-B.pdf")
    let sentinel = Data("unrelated".utf8)
    try sentinel.write(to: collision)
    try await expectRejected(batch)
    let bytes = try Data(contentsOf: collision)
    precondition(bytes == sentinel)
    try manager.removeItem(at: collision)
    try await unchanged()

    for failure in ["SELECT RAISE(ABORT, 'second move')", "SELECT RAISE(IGNORE)",
                    "INSERT INTO invalidTrash VALUES (-1)"] {
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE invalidTrash (scoreID INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
                CREATE TRIGGER rejectTrash BEFORE UPDATE OF deletedAt ON score
                    WHEN OLD.filename = 'B.pdf' BEGIN \(failure); END;
                """)
        }
        async let refresh: Void = store.rescan()
        do {
            try await store.moveToTrash(batch)
            preconditionFailure("Failed trash must restore all files, rows and Dropbox dismissals")
        } catch is DatabaseError {
            precondition(!failure.contains("IGNORE"))
        } catch CocoaError.fileWriteUnknown {
            precondition(failure.contains("IGNORE"))
        }
        try await refresh
        try await unchanged()
        try await queue.write { db in try db.execute(sql: "DROP TRIGGER rejectTrash; DROP TABLE invalidTrash;") }
    }
    print("PASS: occupied trash destination, aborted or skipped update and deferred COMMIT reverse all moves")

    try await store.moveToTrash(batch)
    let trashed = try await queue.read { db in
        let links = try DropboxDismissal.fetchAll(db)
        precondition(Set(links.map(\.fileID)) == Set(names))
        return try Score.filter(Column("deletedAt") != nil).fetchAll(db)
    }
    precondition(trashed.count == 3)
    try await expectRejected(batch)
    for score in trashed {
        let data = try Data(contentsOf: store.fileURL(for: score))
        precondition(data == Data(batch.first(where: { $0.id == score.id })!.filename.utf8))
        try await store.restoreFromTrash(score)
    }
    try await store.rescan()
    let restored = try await queue.read { try Score.available.order(Column("filename")).fetchAll($0) }
    precondition(restored.map(\.id) == batch.map(\.id))
    let annotation = try AnnotationStore(dbQueue: queue).loadCurrent(scoreID: id)
    precondition(annotation.layers.contains { $0.name == "Keep" })
    print("PASS: trash and restore retain identities, bytes, linked file dismissals and annotations")

    // Replaying a stale deletion after restoring must never purge an active row.
    let old = trashed.first { $0.id == id }!
    do {
        try await store.delete(old)
        preconditionFailure("Restored score was purged by stale selection")
    } catch CocoaError.fileReadUnknown {}
    try await store.moveToTrash(restored)
    let parked = try await queue.read { try Score.fetchOne($0, key: id)! }
    let parkedURL = store.fileURL(for: parked)
    let originalBytes = try Data(contentsOf: parkedURL)
    var stale = parked
    stale.deletedAt = .distantPast
    for action in ["restore", "delete"] {
        do {
            if action == "restore" { try await store.restoreFromTrash(stale) }
            else { try await store.delete(stale) }
            preconditionFailure("Wrong trash generation accepted")
        } catch CocoaError.fileReadUnknown {}
        try await queue.write { db in
            let event = action == "restore" ? "UPDATE OF deletedAt" : "DELETE"
            try db.execute(sql: """
                CREATE TRIGGER rollbackTrash BEFORE \(event) ON score
                BEGIN SELECT RAISE(ABORT, 'write failed'); END
                """)
        }
        do {
            if action == "restore" { try await store.restoreFromTrash(parked) }
            else { try await store.delete(parked) }
            preconditionFailure("Failed trash operation must roll back")
        } catch is DatabaseError {}
        try await queue.write { db in try db.execute(sql: "DROP TRIGGER rollbackTrash") }
        let savedBytes = try Data(contentsOf: parkedURL)
        let savedScore = try await queue.read { try Score.fetchOne($0, key: id) }
        precondition(savedBytes == originalBytes && savedScore == parked)
    }

    try Data("foreign".utf8).write(to: parkedURL, options: .atomic)
    do {
        try await store.restoreFromTrash(parked)
        preconditionFailure("Do not restore replaced bytes")
    } catch CocoaError.fileReadUnknown {}
    do {
        try await store.purgeExpiredTrash(now: .distantFuture)
        preconditionFailure("Report stale bytes during automatic purge")
    } catch CocoaError.fileReadUnknown {}
    let preserved = try Data(contentsOf: parkedURL)
    let remaining = try await queue.read { try Score.fetchAll($0) }
    precondition(preserved == Data("foreign".utf8) && remaining == [parked])
    try manager.removeItem(at: parkedURL)
    do {
        try await store.delete(parked)
        preconditionFailure("Keep the native graph when its PDF is missing")
    } catch is CocoaError {}
    let savedAnnotation = try AnnotationStore(dbQueue: queue).loadCurrent(scoreID: id)
    precondition(savedAnnotation == annotation)
    try originalBytes.write(to: parkedURL)
    try Data("new occupant".utf8).write(to: url)
    try await store.restoreFromTrash(parked)
    let recovered = try await queue.read { try Score.fetchOne($0, key: id)! }
    let untouched = try Data(contentsOf: url)
    let recoveredBytes = try Data(contentsOf: store.fileURL(for: recovered))
    precondition(recovered.filename == "A 2.pdf" && recoveredBytes == originalBytes && untouched == Data("new occupant".utf8))
    print("PASS: stale trash generations, missing or replaced bytes, SQL rollback, expiry and collision-safe restore")
}
