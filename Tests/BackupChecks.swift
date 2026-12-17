import Foundation
import GRDB

enum DebugLog { static func write(_ message: String) { print(message) } }

private final class BackupObserver: @unchecked Sendable {
    private let lock = NSLock()
    private var changes = 0
    func changed() { lock.withLock { changes += 1 } }
    var count: Int { lock.withLock { changes } }
}

func checkBackups() async throws {
    let files = FileManager.default
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let docs = temp.appendingPathComponent("Documents")
    try files.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temp) }
    let backups = BackupStore(directory: temp.appendingPathComponent("Backups"))
    let target = try DatabaseQueue(path: temp.appendingPathComponent("live.sqlite").path)
    try AppDatabase.migrator.migrate(target)
    let store = ScoreStore(dbQueue: target, documentsURL: docs)
    let original = Data("first".utf8)
    let replacement = Data("other".utf8)
    let pdf = docs.appendingPathComponent("A.pdf")
    try replacement.write(to: pdf)

    func seed(_ queue: DatabaseQueue, _ title: String, _ bytes: Data) throws {
        let file = try DiskFile(url: pdf)
        try queue.write { db in
            try db.execute(sql: """
                INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt)
                VALUES (1,'A.pdf',?,CURRENT_TIMESTAMP,?,?,?);
                INSERT INTO annotationLayer(id,scoreID,page,name,createdAt) VALUES(1,1,0,?,CURRENT_TIMESTAMP);
                INSERT INTO annotationImage(layerID,page,data) VALUES(1,0,X'0102');
                """, arguments: [title, FileHash.sha256(of: bytes), file.size, file.modified, title])
        }
    }

    func checkLayer(_ queue: DatabaseQueue, title: String) throws {
        let actual = try queue.read { db in
            try String.fetchOne(db, sql: """
                SELECT title FROM score JOIN annotationLayer l ON l.scoreID = score.id
                JOIN annotationImage i ON i.layerID = l.id
                WHERE score.id = 1 AND title = l.name AND i.data = X'0102'
                """)
        }
        precondition(actual == title)
    }

    try seed(target, "Live", replacement)
    let source = try AppDatabase.makeInMemory()
    try seed(source, "Saved", original)
    try await checkBackupCreation(in: temp, live: target, saved: source)
    try await checkBackupSelections(in: temp, live: store, saved: source)
    try await checkTrashRecovery(in: temp)
    try await checkBookmarkBackup(in: temp)
    try await checkIdenticalTrashCopies(in: temp, includeLater: false)
    try await checkIdenticalTrashCopies(in: temp, includeLater: true)
    try await checkAnnotationBackup(in: temp)
    let url = try await backups.create(named: "Saved", from: source)
    let saved = backups.list().first!
    let before = try Data(contentsOf: url)
    let observer = BackupObserver()
    let token = DatabaseRegionObservation(tracking: Table("score")).start(in: target,
        onError: { fatalError($0.localizedDescription) }, onChange: { _ in observer.changed() })
    defer { token.cancel() }
    func reject(_ selected: BackupFile, using backend: BackupStore, store: ScoreStore) async throws {
        let inventory = backups.list()
        do {
            try await backend.restore(selected, into: store)
            preconditionFailure("Unexpected restore of \(selected.name)")
        } catch { }
        try checkLayer(target, title: "Live")
        let unchanged = try Data(contentsOf: pdf)
        precondition(backups.list() == inventory && unchanged == replacement && observer.count == 0)
    }

    let bad = backups.url(named: "Invalid")
    for bytes in [Data(), Data("corrupt".utf8)] {
        try bytes.write(to: bad)
        try await reject(backups.list().first { $0.url == bad }!, using: backups, store: store)
    }
    let absent = backups.list().first { $0.url == bad }!
    try files.removeItem(at: bad)
    try await reject(absent, using: backups, store: store)
    precondition(!files.fileExists(atPath: bad.path))

    func invalidDatabase(_ sql: String, migrated: Bool) throws -> BackupFile {
        let queue = try DatabaseQueue(path: bad.path)
        if migrated { try AppDatabase.migrator.migrate(queue) }
        try queue.writeWithoutTransaction { try $0.execute(sql: sql) }
        try queue.close()
        return backups.list().first { $0.url == bad }!
    }
    for (sql, migrated) in [
        ("CREATE TABLE unrelated(id INTEGER)", false),
        ("INSERT INTO grdb_migrations VALUES ('future')", true),
        ("DROP TABLE annotationImage", true),
        ("PRAGMA foreign_keys = OFF; INSERT INTO annotationImage(layerID,page,data) VALUES(9,0,X'FF')", true)
    ] {
        let selected = try invalidDatabase(sql, migrated: migrated)
        try await reject(selected, using: backups, store: store)
        try files.removeItem(at: bad)
    }
    try await reject(saved, using: backups, store: ScoreStore(dbQueue: target, documentsURL: pdf))
    try await reject(saved, using: BackupStore(directory: pdf), store: store)
    // Exercise the actual SQLite publication failure after the recovery copy was made.
    var config = Configuration()
    config.readonly = true
    let locked = try DatabaseQueue(path: target.path, configuration: config)
    try await reject(saved, using: backups, store: ScoreStore(dbQueue: locked, documentsURL: docs))
    try locked.close()
    print("PASS: missing, empty, invalid, foreign, future and incomplete backups, broken relationships, scan, recovery and publication failures leave library intact")

    let recovery = try await backups.restore(saved, into: store)
    precondition(observer.count == 1)
    let previous = try DatabaseQueue(path: recovery.path)
    try checkLayer(previous, title: "Live")
    try previous.close()
    try checkLayer(target, title: "Saved")
    let fresh = try await target.read { try Score.available.fetchOne($0)! }
    precondition(fresh.id != 1 && fresh.filename == "A.pdf")
    let preserved = try Data(contentsOf: url)
    precondition(before == preserved)
    try original.write(to: pdf)
    try await store.rescan()
    let restored = try await target.read { try Score.available.fetchOne($0)! }
    precondition(restored.id == 1 && restored.title == "Saved")
    try checkLayer(target, title: "Saved")
    print("PASS: restore recovers previous library, refreshes observers and isolates annotations from same-name, same-size, same-date replacements")

    let legacy = try DatabaseQueue(path: bad.path)
    try AppDatabase.migrator.migrate(legacy, upTo: "v1-score")
    try legacy.close()
    let oldBytes = try Data(contentsOf: bad)
    try await backups.restore(backups.list().first { $0.url == bad }!, into: store)
    let migrated = try await target.read { try AppDatabase.migrator.hasCompletedMigrations($0) }
    let retained = try Data(contentsOf: bad)
    precondition(migrated && oldBytes == retained)
    print("PASS: older backups migrate in isolation and original bytes are unchanged")
}

private func checkBackupCreation(in root: URL, live: DatabaseQueue, saved: DatabaseQueue) async throws {
    let files = FileManager.default
    let copies = BackupStore(directory: root.appendingPathComponent("Copies", isDirectory: true))
    async let one = copies.create(named: "Manual", from: live)
    async let two = copies.create(named: "Manual", from: saved)
    let (a, b) = try await (one, two)
    let first = try Data(contentsOf: a)
    let second = try Data(contentsOf: b)
    precondition(a != b && first != second && copies.list().count == 2)
    let original = copies.list().first { $0.url == a }!
    for name in ["../escape", "sub/file", "bad\0name", BackupStore.automaticName.lowercased()] {
        do { try await copies.create(named: name, from: live); preconditionFailure() } catch {}
        do { try copies.rename(original, to: name); preconditionFailure() } catch {}
    }
    do { try copies.rename(original, to: b.deletingPathExtension().lastPathComponent); preconditionFailure() } catch {}
    let retained = try [a, b].map { try Data(contentsOf: $0) }
    precondition(retained == [first, second])

    let current = copies.url(named: BackupStore.automaticName)
    let previous = copies.url(named: BackupStore.previousAutomaticName)
    try files.createSymbolicLink(at: current, withDestinationURL: a)
    await copies.makeAutomaticBackupIfDue(from: live)
    precondition(copies.list().count == 2)
    try files.removeItem(at: current)
    await copies.makeAutomaticBackupIfDue(from: live)
    let early = try Data(contentsOf: current)
    let selected = copies.list().first { $0.url == current }!
    let transfer = try await copies.transferData(for: selected)
    await copies.makeAutomaticBackupIfDue(from: saved)
    precondition(!files.fileExists(atPath: previous.path))
    let later = Date().addingTimeInterval(90000)
    try files.createSymbolicLink(at: previous, withDestinationURL: b)
    await copies.makeAutomaticBackupIfDue(from: saved, now: later)
    let unchanged = try Data(contentsOf: current)
    precondition(unchanged == early)
    try files.removeItem(at: previous)
    await copies.makeAutomaticBackupIfDue(from: saved, now: later)
    do { try copies.delete([selected]); preconditionFailure("Rotated selection deleted the new automatic backup") }
    catch CocoaError.fileReadNoSuchFile {}
    let pair = try [current, previous].map { try Data(contentsOf: $0) }
    precondition(pair[0] != early && pair[1] == early)
    try await rejectStaleTransfer(selected, in: copies)
    precondition(transfer == early)

    let invalid = try DatabaseQueue()
    do { try await copies.create(named: "Manual", from: invalid); preconditionFailure() } catch {}
    await copies.makeAutomaticBackupIfDue(from: invalid, now: later)
    let final = try [current, previous, a, b].map { try Data(contentsOf: $0) }
    precondition(final == pair + [first, second] && copies.list().count == 4)
    let linked = BackupStore(directory: root.appendingPathComponent("Link", isDirectory: true))
    try files.createSymbolicLink(at: linked.directory, withDestinationURL: copies.directory)
    do { try await linked.create(named: "Unsafe", from: live); preconditionFailure() } catch {}
    await linked.makeAutomaticBackupIfDue(from: live, now: later)
    let after = try [current, previous, a, b].map { try Data(contentsOf: $0) }
    precondition(linked.list().isEmpty && after == final && copies.list().count == 4)
    let damaged = Data("damaged".utf8)
    try damaged.write(to: current)
    await copies.makeAutomaticBackupIfDue(from: live, now: later)
    let intact = try [current, previous].map { try Data(contentsOf: $0) }
    precondition(intact == [damaged, early] && copies.list().count == 4)
    print("PASS: collision-safe manual saves, reserved names, atomic rotation, invalid snapshots and symlinks")
}

private func rejectStaleTransfer(_ selected: BackupFile, in copies: BackupStore) async throws {
    do {
        _ = try await copies.transferData(for: selected)
        preconditionFailure("Shared a stale backup selection")
    } catch CocoaError.fileReadNoSuchFile {}
}

private func checkBackupSelections(in root: URL, live: ScoreStore, saved: DatabaseQueue) async throws {
    let copies = BackupStore(directory: root.appendingPathComponent("Selections", isDirectory: true))
    try await copies.create(named: "Alpha", from: live.dbQueue)
    try await copies.create(named: "Bravo", from: saved)
    func selected(_ name: String) -> BackupFile { copies.list().first { $0.name == name }! }
    let alpha = selected("Alpha"), bravo = selected("Bravo")
    precondition(alpha.size == bravo.size)
    try copies.rename(alpha, to: "Saved")
    try copies.rename(bravo, to: "Alpha")
    let changed = selected("Alpha"), kept = selected("Saved")
    precondition(changed.url == alpha.url && !Set([alpha.id]).contains(changed.id))
    let inventory = copies.list()
    try await rejectStaleTransfer(alpha, in: copies)
    let expected = try Data(contentsOf: kept.url)
    let transfer = try await copies.transferData(for: kept)
    do { try await copies.restore(alpha, into: live); preconditionFailure("Restored replacement") }
    catch CocoaError.fileReadNoSuchFile {}
    do { try copies.rename(alpha, to: "Redirect"); preconditionFailure("Renamed replacement") }
    catch CocoaError.fileReadNoSuchFile {}
    do { try copies.delete([kept, alpha]); preconditionFailure("Deleted stale selection") }
    catch CocoaError.fileReadNoSuchFile {}
    let title = try await live.dbQueue.read { db in try Score.fetchOne(db)!.title }
    precondition(title == "Live" && inventory == copies.list())
    try copies.delete([kept, changed])
    try await rejectStaleTransfer(kept, in: copies)
    precondition(copies.list().isEmpty && transfer == expected)
    print("PASS: stale backup selections cannot redirect restore, transfer, rename or batch delete")
}

private func checkTrashRecovery(in root: URL) async throws {
    let docs = root.appendingPathComponent("RecoveryScores")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let copies = BackupStore(directory: root.appendingPathComponent("RecoveryCopies"))
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    func save(_ name: String) async throws -> BackupFile {
        let url = try await copies.create(named: name, from: queue)
        return copies.list().first { $0.url == url }!
    }
    let empty = try await save("Empty")
    let pdf = docs.appendingPathComponent("A.pdf")
    let data = Data("score".utf8)
    try data.write(to: pdf)
    let score = try await store.registerImported(filenames: ["A.pdf"])[0]
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO annotationLayer(scoreID, page, name, createdAt)
            VALUES (?, 0, 'Handwritten', CURRENT_TIMESTAMP)
            """, arguments: [score.id])
    }
    let before = try await save("Active")
    try await store.moveToTrash(score)
    let deleted = try await queue.read { db in try Score.fetchOne(db)! }
    let during = try await save("Deleted")
    let inventory = copies.list()
    do { try await copies.restore(empty, into: store); preconditionFailure("Restore orphaned a deleted PDF") }
    catch CocoaError.fileWriteUnknown {}
    precondition(inventory == copies.list())
    try await copies.restore(before, into: store)
    let retained = try await queue.read { db in try Score.fetchOne(db)! }
    let bytes = try Data(contentsOf: store.fileURL(for: retained))
    precondition(retained.deletedAt != nil && retained.deletedAt == deleted.deletedAt
                 && retained.filename == deleted.filename && retained.id == score.id && bytes == data)

    // The restored file uses a numbered name because the original is occupied.
    try Data("different".utf8).write(to: pdf)
    let pending = try await queue.read { try BackupStore.TrashSnapshot($0, store: store) }
    try await store.restoreFromTrash(retained)
    do {
        try await queue.writeWithoutTransaction { db in try pending.validate(in: db) }
        preconditionFailure("Library publication ignored a concurrent trash restore")
    } catch CocoaError.fileWriteUnknown {}
    // Simulate an older restore that kept only the stale trash row even
    // though the file has already been restored to Documents.
    try await queue.write { db in try deleted.update(db) }
    try await copies.restore(during, into: store)
    try await queue.read { db in
        let active = try Score.available.order(Column("id")).fetchAll(db)
        let count = try Score.fetchCount(db)
        let layer = try String.fetchOne(db, sql: "SELECT name FROM annotationLayer WHERE scoreID = ?", arguments: [score.id])
        precondition(count == 2 && active.count == 2 && active[0].id == score.id && active[0].filename == "A 2.pdf")
        precondition(active[0].sha256 == score.sha256 && active[1].filename == "A.pdf" && layer == "Handwritten")
    }
    print("PASS: recoverable trash survives restore, conflicting restores abort and restored PDFs regain annotations")
}

private func checkAnnotationBackup(in root: URL) async throws {
    let docs = root.appendingPathComponent("MarkedScores")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let pdf = docs.appendingPathComponent("Music.pdf")
    let original = fixturePDF("Music", pages: 1)
    try original.write(to: pdf)
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    try await store.rescan()
    let score = try await queue.read { try Score.available.fetchOne($0)! }
    let doc = AnnotationDocument(scoreID: score.id!, sha256: score.sha256, addedAt: score.addedAt)
    let annotations = AnnotationStore(dbQueue: queue)
    let first = AnnotationLayer(id: -1, scoreID: doc.scoreID, page: 0, name: "Notes",
                                position: 0, isVisible: true, createdAt: Date())
    var second = first
    second.id = -2
    second.position = 1
    second.name = "Ink"
    let label = AnnotationMark(id: -3, layerID: -1, page: 0, kind: .text, content: "Cue",
                               x: 10, y: 30, size: 14, colour: "#FF0000", textWidth: 110)
    let stamp = AnnotationMark(id: -4, layerID: -2, page: 0, kind: .stamp, content: "music.half",
                               x: 50, y: 60, size: 20, colour: "#000000", tinted: false)
    // Drawing blobs remain opaque to the store. Reorder their test bytes on edit.
    let draft = AnnotationSnapshot(layers: [first, second],
        drawings: [DrawingKey(layerID: -2, page: 0): Data([1, 2, 3])], marks: [label, stamp])
    let initial = try annotations.commit(doc, replacing: .init(), with: draft)
    let key = DrawingKey(layerID: initial.layerIDs[-2]!, page: 0)
    var edit = initial.snapshot
    edit.layers[0].position = 1
    edit.layers[1].position = 0
    edit.layers[1].isVisible = false
    edit.marks[0].content = "Cue\nrit."
    edit.marks[1].tinted = true
    edit.drawings[key] = Data([3, 1, 2])
    let saved = try annotations.commit(doc, replacing: initial.snapshot, with: edit).snapshot
    edit.layers.reverse()
    precondition(saved == edit)
    let backups = BackupStore(directory: root.appendingPathComponent("MarkedBackups"))
    try await backups.create(named: "Marked", from: queue)
    let undone = try annotations.commit(doc, replacing: saved, with: initial.snapshot)
    precondition(undone.snapshot == initial.snapshot)
    try await backups.restore(backups.list().first!, into: store)
    let restored = try annotations.loadCurrent(doc)
    precondition(restored == saved)
    let preview = try annotations.loadCurrent(scoreID: doc.scoreID, visiblePage: 0)
    precondition(preview.drawings.isEmpty && preview.marks == [saved.marks[0]])
    var export = PDFExportSnapshots(items: [.score(score)], store: annotations)
    let output = try await export.next(for: score)
    let bytes = try Data(contentsOf: pdf)
    precondition(output.snapshot == saved && bytes == original)
    print("PASS: restored editable ink, label, stamp and layer order survive rollback, preview and export snapshot")
}

/// Restore a trashed score after importing a distinct copy with the same
/// name and bytes, with and without the latter's edits in the backup.
private func checkIdenticalTrashCopies(in root: URL, includeLater: Bool) async throws {
    let docs = root.appendingPathComponent("Twins-\(includeLater)")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let backups = BackupStore(directory: root.appendingPathComponent("Snapshots-\(includeLater)"))
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let bytes = fixturePDF("Same", pages: 1)
    let pdf = docs.appendingPathComponent("A.pdf")
    func add(_ label: String) async throws -> Score {
        try bytes.write(to: pdf, options: .withoutOverwriting)
        let score = try await store.registerImported(filenames: ["A.pdf"])[0]
        try await queue.write { db in
            try db.execute(sql: """
                INSERT INTO annotationLayer(scoreID, page, name, createdAt) VALUES (?, 0, ?, CURRENT_TIMESTAMP)
                """, arguments: [score.id, label])
        }
        try store.saveNote(.init(text: label), for: score, page: 0, replacing: .init())
        return score
    }
    let original = try await add("Original")
    try await store.moveToTrash(original)
    let deleted = try await queue.read { db in try Score.fetchOne(db, key: original.id)! }
    if !includeLater { try await backups.create(named: "Saved", from: queue) }
    let later = try await add("Later")
    if includeLater { try await backups.create(named: "Saved", from: queue) }
    let selected = backups.list().first!
    precondition(original.fileIdentity != later.fileIdentity && original.sha256 == later.sha256)
    try await store.restoreFromTrash(deleted)
    let recovered = try await queue.read { db in try Score.fetchOne(db, key: original.id)! }
    precondition(recovered.filename == "A 2.pdf" && recovered.fileIdentity == original.fileIdentity)
    // An unverified current row must not let a same-name candidate win.
    let inventory = backups.list()
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET fileIdentity = NULL WHERE id = ?", arguments: [original.id])
    }
    do { try await backups.restore(selected, into: store); preconditionFailure("Ambiguous restore was published") }
    catch CocoaError.fileWriteUnknown {}
    let originalNote = try store.loadNote(for: original, page: 0)
    let laterNote = try store.loadNote(for: later, page: 0)
    precondition(backups.list() == inventory && originalNote.text == "Original" && laterNote.text == "Later")
    try await queue.write { db in try recovered.update(db) }

    try await backups.restore(selected, into: store)
    try await store.rescan()
    try await queue.read { db in
        let rows = try Score.available.order(Column("id")).fetchAll(db)
        let count = try Score.fetchCount(db)
        precondition(rows.count == 2 && count == 2 && rows[0].id == original.id)
        precondition(rows[0].filename == "A 2.pdf" && rows[0].fileIdentity == original.fileIdentity)
        precondition(rows[1].filename == "A.pdf" && rows[1].fileIdentity == later.fileIdentity)
        if includeLater { precondition(rows[1].id == later.id) }
        for (index, score) in rows.enumerated() {
            let labels = try String.fetchAll(db, sql: "SELECT name FROM annotationLayer WHERE scoreID = ?", arguments: [score.id])
            let notes = try String.fetchAll(db, sql: "SELECT text FROM scoreNote WHERE scoreID = ?", arguments: [score.id])
            let expected = index == 0 ? ["Original"] : (includeLater ? ["Later"] : [])
            precondition(labels == expected && notes == expected)
        }
    }
    print("PASS: numbered recovery keeps original layers and notes on the right equal-byte PDF, later archived: \(includeLater)")
}

private func checkBookmarkBackup(in root: URL) async throws {
    let docs = root.appendingPathComponent("BookmarkScores")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let copies = BackupStore(directory: root.appendingPathComponent("BookmarkCopies"))
    let queue = try DatabaseQueue()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let pdf = docs.appendingPathComponent("Book.pdf")
    let bytes = fixturePDF("Book", pages: 1)
    try bytes.write(to: pdf)
    try AppDatabase.migrator.migrate(queue, upTo: "score-libraries")
    // Same title and page, but two independent identities. Backfill must
    // inherit the parent's membership even with another library active.
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt, composer)
            VALUES(1, 'Book.pdf', 'Book', 1, CURRENT_TIMESTAMP, ?, ?, CURRENT_TIMESTAMP, 'Parent');
            INSERT INTO scoreLibrary VALUES(1, 'Book', 0), (2, 'Part', 1);
            INSERT INTO library_score VALUES(1, 1);
            INSERT INTO activeLibrary VALUES(1, 2);
            INSERT INTO pageBookmark(id, scoreID, title, startPage, endPage, createdAt)
            VALUES(21, 1, 'Cue', 0, NULL, CURRENT_TIMESTAMP), (22, 1, 'Cue', 0, 0, CURRENT_TIMESTAMP);
            """, arguments: [FileHash.sha256(of: bytes), bytes.count])
    }
    let legacy = try await copies.create(named: "Legacy", from: queue)
    try AppDatabase.migrator.migrate(queue)
    try await copies.restore(copies.list().first { $0.url == legacy }!, into: store)
    let (pageID, itemID) = try await queue.write { db in
        let entries = try Score.availableEntries.order(Column("bookmarkID")).fetchAll(db)
        precondition(entries.count == 3 && entries[1].bookmarkID == 21 && entries[2].isItemBookmark)
        let page = entries[1].id!, item = entries[2].id!
        let inherited = try LibrarySnapshot.load(db)
        precondition(inherited.activeID == 2 && inherited.scores == [1: [1, page, item]])
        try db.execute(sql: """
            UPDATE score SET title = 'Solo', composer = 'Child', rating = 4 WHERE id = ?;
            UPDATE library_score SET libraryID = 2 WHERE itemID = ?;
            INSERT INTO setlist(id, title, createdAt) VALUES(1, 'Program', CURRENT_TIMESTAMP);
            INSERT INTO setlistItem(setlistID, scoreID, position) VALUES(1, ?, 0), (1, ?, 1), (1, ?, 2);
            """, arguments: [item, item, item, page, item])
        return (page, item)
    }
    let current = try await copies.create(named: "Current", from: queue)
    let saved = copies.list().first { $0.url == current }!
    let parent = try await queue.write { db in
        try db.execute(sql: "DELETE FROM pageBookmark WHERE id = 22")
        return try Score.available.fetchOne(db)!
    }
    try await store.moveToTrash(parent)
    try await copies.restore(saved, into: store)
    let trashed = try await queue.read { db in
        let hidden = try Score.availableEntries.fetchCount(db)
        let rows = try Score.filter(Column("deletedAt") != nil).order(Column("id")).fetchAll(db)
        precondition(hidden == 0 && rows.count == 3 && rows[0].id == parent.id)
        return rows[0]
    }
    try await store.restoreFromTrash(trashed)
    // Repeated publication and rescan must not recreate children or setlist occurrences.
    try await copies.restore(saved, into: store)
    try await store.rescan()
    try await queue.read { db in
        let all = try Score.fetchCount(db)
        let rows = try Score.availableEntries.order(Column("bookmarkID")).fetchAll(db)
        precondition(all == 3 && rows.map(\.id) == [parent.id, pageID, itemID])
        precondition(rows[0].composer == "Parent" && rows[1].composer == "Parent" && rows[1].title == "Cue")
        let item = rows[2]
        precondition(item.filename == ".Bookmarks/22" && item.documentFilename == "Book.pdf")
        precondition(item.isItemBookmark && item.title == "Solo" && item.composer == "Child" && item.rating == 4)
        let titles = try String.fetchAll(db, sql: "SELECT title FROM pageBookmark ORDER BY id")
        let ids = try Int64.fetchAll(db, sql: "SELECT scoreID FROM setlistItem ORDER BY position")
        let state = try LibrarySnapshot.load(db)
        precondition(titles == ["Cue", "Solo"] && ids == [itemID, pageID, itemID])
        precondition(state.scores == [1: [1, pageID], 2: [itemID]] && state.activeID == 2)
        try db.checkForeignKeys()
    }
    let unchanged = try Data(contentsOf: pdf)
    precondition(unchanged == bytes && !FileManager.default.fileExists(atPath: docs.appendingPathComponent(".Bookmarks").path))
    print("PASS: backup migration, hidden trash, repeated bookmark identities, independent metadata and library membership")
}
