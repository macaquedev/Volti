import Foundation
import GRDB

func checkScoreNotes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let docs = root.appendingPathComponent("Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await checkBookmarkNotes(root)
    let pdf = docs.appendingPathComponent("A.pdf")
    let original = fixturePDF("A", pages: 2)
    try original.write(to: pdf)
    let queue = try DatabaseQueue(path: root.appendingPathComponent("live.sqlite").path)
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let migrator = AppDatabase.migrator
    try migrator.migrate(queue, upTo: "score-midi-commands")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt)
            VALUES ('A.pdf', 'A', 2, CURRENT_TIMESTAMP, ?, ?, CURRENT_TIMESTAMP)
            """, arguments: [FileHash.sha256(of: original), original.count])
    }
    let copies = BackupStore(directory: root.appendingPathComponent("Backups"))
    let legacy = try await copies.create(named: "Before Notes", from: queue)
    try migrator.migrate(queue)
    let score = try await queue.read { db in try Score.available.fetchOne(db)! }

    let note = ScoreNote(text: "  Cue ♭\nAprès 🎵  ", remind: true)
    try store.saveNote(note, for: score, page: 0, replacing: .init())
    try checkNotes(store, score, [note, .init()])
    let saved = try await copies.create(named: "Saved", from: queue)
    try await checkNoteCopies(store, score, note)
    try await checkNoteConflicts(store, score, note)
    let bytes = try Data(contentsOf: pdf)
    precondition(bytes == original)

    func restore(_ url: URL, expecting expected: ScoreNote) async throws {
        try await copies.restore(copies.list().first { $0.url == url }!, into: store)
        let loaded = try store.loadNote(for: score, page: 0)
        precondition(loaded == expected)
    }
    try await restore(legacy, expecting: .init())
    try await restore(saved, expecting: note)
    try await queue.write { db in
        try db.execute(sql: "DELETE FROM score")
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM scoreNote")
        precondition(count == 0)
    }
    print("PASS: private page notes, reminder, backup upgrade, stale saves, copy, merge, rearrangement and unchanged PDFs")
}

private func checkNotes(_ store: ScoreStore, _ score: Score, _ expected: [ScoreNote]) throws {
    let actual = try (0..<score.pageCount).map { try store.loadNote(for: score, page: $0) }
    precondition(actual == expected)
}

private func checkNoteCopies(_ store: ScoreStore, _ score: Score, _ note: ScoreNote) async throws {
    let blank = ScoreNote(), other = ScoreNote(text: "Other")
    try await store.dbQueue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER rejectNotes BEFORE INSERT ON scoreNote
            BEGIN SELECT RAISE(ABORT, 'Note copy failed'); END
            """)
    }
    do { try await store.duplicate([score]); preconditionFailure("Published an incomplete clone") }
    catch is DatabaseError {}
    try await store.dbQueue.write { db in
        try db.execute(sql: "DROP TRIGGER rejectNotes")
        let count = try Score.fetchCount(db)
        precondition(count == 1)
    }
    let inventory = try FileManager.default.contentsOfDirectory(atPath: store.documentsURL.path)
    precondition(inventory == ["A.pdf"])
    try await store.duplicate([score])
    let clone = try await store.dbQueue.read { db in try Score.filter(Column("filename") == "A 2.pdf").fetchOne(db)! }
    try checkNotes(store, clone, [note, blank])
    try store.saveNote(other, for: clone, page: 0, replacing: note)
    try checkNotes(store, score, [note, blank])
    let merged = try await store.merge([clone, score, clone], title: "Together")
    try checkNotes(store, merged, [other, blank, note, blank, other, blank])
    let page = RearrangementPage(source: .score(score, page: 0), rotation: 90)
    let insert = RearrangementPage(source: .score(clone, page: 0))
    let omitted = RearrangementPage(source: .score(score, page: 1))
    let parts = try await store.rearrange(score, sections: [[page, insert, page], [omitted]], named: "Part", activeID: nil)
    try checkNotes(store, parts[0], [note, other, note])
    try checkNotes(store, parts[1], [blank])
    try store.saveNote(blank, for: parts[0], page: 0, replacing: note)
    try checkNotes(store, parts[0], [blank, other, note])
}

private func checkNoteConflicts(_ store: ScoreStore, _ score: Score, _ note: ScoreNote) async throws {
    try rejectNote(store, score, -1, note)
    try rejectNote(store, score, score.pageCount, note)
    var stale = score
    stale.addedAt.addTimeInterval(-5)
    try rejectNote(store, stale, 0, note)
    for change in ["deletedAt=CURRENT_TIMESTAMP", "missingFilename='A.pdf'", "sha256='replacement'"] {
        let revised = try await store.dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET \(change) WHERE id = ?", arguments: [score.id])
            return try Score.fetchOne(db, key: score.id)!
        }
        try rejectNote(store, score, 0, note)
        if revised.sha256 != score.sha256 { try checkNotes(store, revised, [.init(), .init()]) }
        try await store.dbQueue.write { db in try score.update(db) }
    }
    let quiet = ScoreNote(text: note.text)
    try store.saveNote(quiet, for: score, page: 0, replacing: note)
    do { try store.saveNote(.init(), for: score, page: 0, replacing: note); preconditionFailure("Lost newer note") }
    catch CocoaError.fileWriteUnknown {}
    try checkNotes(store, score, [quiet, .init()])
    try store.saveNote(.init(text: " \n", remind: true), for: score, page: 0, replacing: quiet)
    let count = try await store.dbQueue.read { db in
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM scoreNote WHERE scoreID = ?", arguments: [score.id])
    }
    precondition(count == 0)
}

private func rejectNote(_ store: ScoreStore, _ target: Score, _ page: Int, _ note: ScoreNote) throws {
    do { _ = try store.loadNote(for: target, page: page); preconditionFailure("Loaded stale note") }
    catch ReaderStorage.Conflict.score {}
    do { try store.saveNote(.init(), for: target, page: page, replacing: note); preconditionFailure("Saved stale note") }
    catch ReaderStorage.Conflict.score {}
}

private func checkBookmarkNotes(_ root: URL) async throws {
    let docs = root.appendingPathComponent("Item Documents", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    let pdf = fixturePDF("Parent", pages: 4)
    try pdf.write(to: docs.appendingPathComponent("Parent.pdf"))
    let queue = try DatabaseQueue(path: root.appendingPathComponent("items.sqlite").path)
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let migrator = AppDatabase.migrator
    try migrator.migrate(queue, upTo: "bookmark-scores")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt)
            VALUES (1, 'Parent.pdf', 'Parent', 4, CURRENT_TIMESTAMP, ?, ?, CURRENT_TIMESTAMP);
            INSERT INTO pageBookmark(id, scoreID, title, startPage, endPage, createdAt) VALUES
                (11, 1, 'Middle', 1, 2, CURRENT_TIMESTAMP), (12, 1, 'Twin', 1, 2, CURRENT_TIMESTAMP),
                (13, 1, 'Tail', 2, 3, CURRENT_TIMESTAMP);
            INSERT INTO scoreNote SELECT id, sha256, 1, 'Cue', 1 FROM score WHERE bookmarkID IN (11,12);
            INSERT INTO scoreNote VALUES (1, 'previous', 1, 'Parent note', 0);
            INSERT INTO scoreNote SELECT id, 'previous', 1, 'Variant', 1 FROM score WHERE bookmarkID = 11;
            INSERT INTO scoreNote SELECT id, 'other', 1, 'Shared', bookmarkID = 11 FROM score WHERE bookmarkID IN (11,12);
            INSERT INTO scoreNote SELECT id, 'older', 7, 'Earlier', 1 FROM score WHERE bookmarkID = 11;
            """, arguments: [FileHash.sha256(of: pdf), pdf.count])
    }
    let copies = BackupStore(directory: root.appendingPathComponent("Item backups"))
    let before = try await copies.create(named: "Before", from: queue)
    try migrator.migrate(queue)
    try await checkRecoveredNotes(queue)
    try await checkSharedNoteEdits(store)
    try await copies.restore(copies.list().first { $0.url == before }!, into: store)
    try await checkRecoveredNotes(queue)
    try await queue.write { db in try db.execute(sql: "DELETE FROM pageBookmark") }
    let after = try await copies.create(named: "After", from: queue)
    try await queue.write { db in try db.execute(sql: "DELETE FROM score") }
    try await copies.restore(copies.list().first { $0.url == after }!, into: store)
    try await checkRecoveredNotes(queue)
    print("PASS: shared Item notes, absolute pages, stale origins, conflicting legacy notes and backup recovery")
}

private func checkRecoveredNotes(_ queue: DatabaseQueue) async throws {
    try await queue.read { db in
        try db.checkForeignKeys()
        let notes = try String.fetchAll(db, sql: """
            SELECT text FROM scoreNote WHERE scoreID = 1 AND (
                (sha256 = (SELECT sha256 FROM score WHERE id = 1) AND page = 1 AND remind = 1)
                OR (sha256 = 'previous' AND page = 1 AND remind = 0)
                OR (sha256 = 'older' AND page = 7 AND remind = 1)) ORDER BY text
            """)
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM scoreNote")
        precondition(notes == ["Cue", "Earlier", "Parent note"] && count == 3)
        let variants = try String.fetchAll(db, sql: """
            SELECT sha256 || ':' || bookmarkID || ':' || title || ':' || text || ':' || remind
            FROM scoreNoteRecovery WHERE scoreID = 1 AND page = 1 AND startPage = 1 AND endPage = 2
            ORDER BY sha256, bookmarkID
            """)
        precondition(variants == ["other:11:Middle:Shared:1", "other:12:Twin:Shared:0", "previous:11:Middle:Variant:1"])
    }
}

private func checkSharedNoteEdits(_ store: ScoreStore) async throws {
    let scores = try await store.dbQueue.read { db in try Score.fetchAll(db, sql: "SELECT * FROM score ORDER BY id") }
    let parent = scores[0], middle = scores[1], twin = scores[2], tail = scores[3]
    let cue = ScoreNote(text: "Cue", remind: true), edit = ScoreNote(text: "Changed")
    let original = try [parent, middle, twin].map { try store.loadNote(for: $0, page: 1) }
    precondition(original == [cue, cue, cue])
    let document = try store.saveNote(edit, for: middle, page: 1, replacing: cue)
    precondition(document == AnnotationDocument(scoreID: 1, sha256: parent.sha256, addedAt: parent.addedAt))
    try checkNotes(store, parent, [.init(), edit, .init(), .init()])
    do { try store.saveNote(.init(), for: twin, page: 1, replacing: cue); preconditionFailure("Stale Item save") }
    catch CocoaError.fileWriteUnknown {}
    try store.saveNote(cue, for: parent, page: 1, replacing: edit)
    let updated = try store.loadNote(for: middle, page: 1)
    precondition(updated == cue)
    try store.saveNote(.init(), for: twin, page: 1, replacing: cue)
    try store.saveNote(edit, for: tail, page: 3, replacing: .init())
    try rejectNote(store, tail, 1, .init())
    try await store.dbQueue.write { db in try db.execute(sql: "UPDATE pageBookmark SET startPage = 1 WHERE id = 13") }
    try rejectNote(store, tail, 3, edit)
    try checkNotes(store, parent, [.init(), .init(), .init(), edit])
    try await store.dbQueue.write { db in try db.execute(sql: "UPDATE score SET addedAt = '2000-01-01' WHERE id = 1") }
    try rejectNote(store, middle, 1, .init())
}
