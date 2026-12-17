import Foundation
import GRDB

@MainActor
func checkPageSavers() async throws {
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let added = Date(timeIntervalSince1970: 123.456789)
    let paper = AnnotationDocument(scoreID: 1, sha256: "original", addedAt: added)
    let clone = AnnotationDocument(scoreID: 2, sha256: "original", addedAt: added)
    try await queue.write { db in
        for id in 1...2 {
            try db.execute(sql: """
                INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt)
                    VALUES (?, ?, 'Music', 80, ?, 'original', 100, ?)
                """, arguments: [id, "\(id).pdf", added, added])
        }
        try db.execute(sql: """
            CREATE TABLE turns (scoreID INTEGER, page INTEGER);
            CREATE TRIGGER recordPage AFTER UPDATE OF lastPage ON score
                WHEN NEW.lastPage != OLD.lastPage BEGIN
                    INSERT INTO turns VALUES (NEW.id, NEW.lastPage);
                END;
            """)
    }
    func check(_ id: Int64, _ page: Int, half: Int = 0, opened: Bool = false) async throws {
        let row = try await queue.read { db in try Score.fetchOne(db, key: id)! }
        precondition(row.lastPage == page && row.lastHalf == half && (row.lastOpenedAt != nil) == opened)
    }

    let (started, signal) = AsyncStream<Void>.makeStream()
    let (gate, release) = AsyncStream<Void>.makeStream()
    let writers = PageSavers { update, document in
        if document == paper, update.position?.page == 1 {
            signal.finish()
            for await _ in gate {}
        }
        do { try await store.saveReadingState(update, for: document) }
        catch { preconditionFailure("Unexpected save error: \(error)") }
    }
    var first: PageSaver? = writers.saver(for: paper)
    first?.schedule(.init(page: 1, half: 0))
    for await _ in started {}
    for index in 2...65 { first?.schedule(.init(page: index, half: 0)) }
    var newer: PageSaver? = writers.saver(for: paper)
    precondition(first === newer)
    first = nil
    newer?.schedule(.init(page: 3, half: 1))
    newer?.markOpened()
    newer = nil

    // The blocked score has no readers left. Other scores still make progress.
    let other = writers.saver(for: clone)
    other.schedule(.init(page: 8, half: 0))
    // A drain that also waits for score 1 would never reach the normal release below.
    let watchdog = Task { @MainActor in
        do { try await Task.sleep(for: .seconds(30)) }
        catch { return false }
        release.finish()
        return true
    }
    await writers.drain(scoreIDs: [2])
    watchdog.cancel()
    let releasedEarly = await watchdog.value
    precondition(!releasedEarly, "Filtered drain stalled with score 1 blocked")
    try await check(2, 8)
    try await check(1, 0)

    // Release the stalled write while the replacement drains all outstanding
    // savers. Reuse identical IDs, hash and date in the restored library.
    Task { @MainActor in release.finish() }
    try await writers.replacingLibrary {
        try await check(1, 3, half: 1, opened: true)
        let turns = try await queue.read { try Int.fetchAll($0, sql: "SELECT page FROM turns WHERE scoreID = 1 ORDER BY rowid") }
        precondition(turns == [1, 3])
        try await queue.write { try $0.execute(sql: "UPDATE score SET lastPage = 0, lastHalf = 0, lastOpenedAt = NULL") }
        other.schedule(.init(page: 9, half: 0))
        await writers.drain()
        try await check(2, 0)
    }
    other.schedule(.init(page: 10, half: 0))
    other.markOpened()
    let current = writers.saver(for: clone)
    precondition(other !== current)
    // A failed restore unblocks the original generation.
    do {
        try await writers.replacingLibrary { throw CocoaError(.fileReadCorruptFile) }
        preconditionFailure("Expected restore failure")
    } catch CocoaError.fileReadCorruptFile {}
    precondition(writers.saver(for: clone) === current)
    current.schedule(.init(page: 5, half: 1))
    await writers.drain()
    try await check(1, 0)
    try await check(2, 5, half: 1)
    print("PASS: shared page saver, bounded burst, independent clones, closed readers, restore barrier and failed restore")

    func reject(_ position: LastPosition) async throws {
        do {
            try await store.saveReadingState(.init(openedAt: Date(), position: position), for: paper)
            preconditionFailure("Accepted an invalid or stale position")
        } catch ReaderStorage.Conflict.score {}
        try await check(1, 0)
    }
    try await reject(.init(page: -1, half: 0))
    try await reject(.init(page: 80, half: 0))
    try await reject(.init(page: 0, half: 2))
    for change in ["sha256 = 'revision'", "addedAt = CURRENT_TIMESTAMP",
                   "missingFilename = 'Missing.pdf'", "deletedAt = CURRENT_TIMESTAMP"] {
        try await queue.write { try $0.execute(sql: "UPDATE score SET \(change) WHERE id = 1") }
        try await reject(.init(page: 7, half: 1))
        try await queue.write {
            try $0.execute(sql: """
                UPDATE score SET sha256 = 'original', addedAt = ?, missingFilename = NULL, deletedAt = NULL WHERE id = 1
                """, arguments: [added])
        }
    }
    try await queue.write { try $0.execute(sql: "UPDATE score SET filename = 'Renamed.pdf' WHERE id = 1") }
    let renamed = writers.saver(for: paper)
    renamed.schedule(.init(page: 7, half: 1))
    await writers.drain()
    renamed.markOpened()
    await writers.drain()
    try await check(1, 7, half: 1, opened: true)
    print("PASS: stale reading positions, bounds, availability and rename-safe split halves")

    // An item on parent pages 2–3 has its own opening date and relative position.
    let item = try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
                VALUES (1, 'Excerpt', 1, 2, ?)
            """, arguments: [added.addingTimeInterval(60)])
        return try Score.fetchOne(db, sql: "SELECT * FROM score WHERE parentScoreID = 1")!
    }
    let itemID = item.id!
    let child = AnnotationDocument(scoreID: itemID, sha256: item.sha256, addedAt: item.addedAt)
    let saver = writers.saver(for: child)
    precondition(saver !== renamed && item.documentID == paper.scoreID && item.pageCount == 2)
    saver.markOpened()
    saver.schedule(.init(page: 1, half: 1))
    await writers.drain(scoreIDs: [itemID])
    try await check(itemID, 1, half: 1, opened: true)
    try await check(1, 7, half: 1, opened: true)
    do {
        try await store.saveReadingState(.init(position: .init(page: 2, half: 0)), for: child)
        preconditionFailure("Accepted an absolute page outside the bookmark")
    } catch ReaderStorage.Conflict.score {}
    try await check(itemID, 1, half: 1, opened: true)
    print("PASS: independent bookmark position and split half, bounded by the item span")
}
