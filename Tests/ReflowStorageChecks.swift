import Foundation
import GRDB

func checkReflowStorage() async throws {
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let date = Date(timeIntervalSince1970: 100.123456)
    let document = AnnotationDocument(scoreID: 1, sha256: "abc", addedAt: date)
    let other = AnnotationDocument(scoreID: 2, sha256: "abc", addedAt: date)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt, pageCount)
            VALUES (1, 'A.pdf', 'A', ?, 'abc', 42, CURRENT_TIMESTAMP, 3),
                   (2, 'B.pdf', 'B', ?, 'abc', 42, CURRENT_TIMESTAMP, 3);
            INSERT INTO annotationLayer(id, scoreID, page, name, createdAt)
            VALUES (1, 1, 0, 'Original', CURRENT_TIMESTAMP);
            INSERT INTO annotationDrawing VALUES (1, 0, X'1234');
            """, arguments: [date, date])
    }
    let annotations = AnnotationStore(dbQueue: queue)
    let original = try annotations.loadCurrent(scoreID: 1)
    let first = try await store.loadReflow(for: document)
    let second = try await store.loadReflow(for: document)
    precondition(first.zones.isEmpty && first == second)

    let boxes = [CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2),
                 CGRect(x: 0, y: 0.3, width: 1, height: 0.2)]
    let zones = [0: boxes, 2: []]
    let saved = try await store.saveReflow(zones: zones, replacing: first)
    let loaded = try await store.loadReflow(for: document)
    let unchanged = try await store.saveReflow(zones: zones, replacing: saved)
    let copy = try await store.loadReflow(for: other)
    precondition(saved == loaded && saved == unchanged && loaded.zones == zones && copy.zones.isEmpty)

    // A restore can reuse the ID and digest with an identical empty baseline.
    let changed = AnnotationDocument(scoreID: 2, sha256: "abc", addedAt: date.addingTimeInterval(1))
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET addedAt = ? WHERE id = 2", arguments: [changed.addedAt])
    }
    do {
        _ = try await store.loadReflow(for: other)
        preconditionFailure("Loaded a replacement score into a stale reader")
    } catch ReaderStorage.Conflict.score {}
    do {
        _ = try await store.saveReflow(zones: zones, replacing: copy)
        preconditionFailure("Committed a draft to a replacement with identical bytes")
    } catch ReaderStorage.Conflict.score {}
    let clean = try await store.loadReflow(for: changed)
    precondition(clean.zones.isEmpty && clean.revision == nil && clean != copy)

    func reject(_ draft: [Int: [CGRect]], _ baseline: ReflowSnapshot, _ expected: ReflowSnapshot.Failure) async throws {
        do {
            _ = try await store.saveReflow(zones: draft, replacing: baseline)
            preconditionFailure("Accepted an invalid Reflow edit")
        } catch let error as ReflowSnapshot.Failure { precondition(error == expected) }
    }
    try await reject([1: boxes], second, .changed)
    try await reject([3: boxes], saved, .invalid)
    try await reject([-1: []], saved, .invalid)
    for box in [CGRect.zero, CGRect(x: 0, y: 0, width: -1, height: 1),
                CGRect(x: 0.5, y: 0, width: 1, height: 1),
                CGRect(x: 0, y: CGFloat.nan, width: 1, height: 1)] {
        try await reject([0: [box]], saved, .invalid)
    }

    try await queue.write { db in try db.execute(sql: "UPDATE score SET sha256 = 'new' WHERE id = 1") }
    do {
        _ = try await store.saveReflow(zones: [:], replacing: saved)
        preconditionFailure("Overwrote a replaced document")
    } catch ReaderStorage.Conflict.score {}
    let replacement = try await store.loadReflow(for: AnnotationDocument(scoreID: 1, sha256: "new", addedAt: date))
    precondition(replacement.zones.isEmpty)
    try await queue.write { db in try db.execute(sql: "UPDATE score SET sha256 = 'abc' WHERE id = 1") }
    let reset = try await store.saveReflow(zones: [:], replacing: saved)
    precondition(reset.zones.isEmpty && reset != first)
    try await reject(zones, first, .changed)
    let after = try annotations.loadCurrent(scoreID: 1)
    precondition(after == original)
    let remaining = try await queue.write { db in
        try db.execute(sql: "DELETE FROM score WHERE id = 1")
        return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reflowZones")
    }
    precondition(remaining == 0)
    print("PASS: Reflow order, blank overrides, geometry, concurrent edits, reset, document identity and cascade")
}
