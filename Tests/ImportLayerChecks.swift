import Foundation
import GRDB

func checkImportLayers() throws {
    typealias Batch = ForScoreImportLayers
    let queue = try AppDatabase.makeInMemory()
    let store = AnnotationStore(dbQueue: queue)
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt, pageCount)
                VALUES (1, 'A.pdf', 'Library', CURRENT_TIMESTAMP, 'hash', 42, CURRENT_TIMESTAMP, 10);
            INSERT INTO annotationLayer(scoreID, page, name, createdAt) VALUES (1, 0, 'Local', CURRENT_TIMESTAMP);
            INSERT INTO annotationDrawing(layerID, page, data) VALUES (1, 0, X'01');
            """)
    }
    var score = try queue.read { try Score.fetchOne($0, key: 1)! }
    let record = try ForScoreLibrary(plist: .dict([
        "A.pdf|composer": .array([.string("First"), .string("Second")]),
        "A.pdf|key": .int(220), "A.pdf|rating": .int(2), "A.pdf|difficulty": .int(3),
        "A.pdf|minutes": .int(83), "A.pdf|seconds": .int(45), "A.pdf|bpm": .int(120),
        "A.pdf|tags": .string("Solo"), "A.pdf|unknown": .string("other")
    ])).scores["A.pdf"]!
    let unmapped = record.apply(to: &score)
    precondition(unmapped == ["unknown"])
    let expected = ForScoreMetadata(composer: "First, Second", tags: "Solo", rating: 2, difficulty: 3,
                                    tempo: 120, musicalKey: "D♯ major", durationSeconds: 5025)
    precondition(ForScoreMetadata(score) == expected)
    let malformed = ForScoreScoreRecord(fields: [
        "minutes": .int(1), "seconds": .int(62), "rating": .bool(true), "bpm": .real(12.4), "key": .int(-1)
    ])
    let skipped = malformed.apply(to: &score)
    precondition(skipped == malformed.fields.keys.sorted() && ForScoreMetadata(score) == expected)
    let legacy = ForScoreScoreRecord(fields: ["duration": .int(5), "musicalKey": .string("C major")])
    let legacySkipped = legacy.apply(to: &score)
    precondition(legacySkipped.isEmpty && score.musicalKey == "C major" && score.durationSeconds == 5)
    print("PASS: shared backup metadata, legacy aliases and malformed duration preserving existing local values")

    let filename = "A.pdf"
    let drawings = [1, 2].map { ForScoreBackup.PageDrawing(filename: filename, page: $0) }
    let text = ForScoreTextAnnotation(text: "Change", originX: 0.45, originY: 0.2, width: 40, height: 26,
                                      fontSize: 16, colourName: "Blue", layerID: "B")
    enum Failure: Error { case page, archive, crop }
    func batch(_ failure: Failure? = nil) throws -> Batch {
        try Batch.prepare(drawings: drawings, texts: [1: [text]], pageSize: { index in
            if index == 1 && failure == .page { throw Failure.page }
            return CGSize(width: 612, height: 790)
        }, read: { drawing in
            if drawing.page == 2 && failure == .archive { throw Failure.archive }
            return [ForScoreLayer(name: "Ink", layerID: "A", isVisible: false, png: Data([UInt8(drawing.page)])),
                    ForScoreLayer(name: "Words", layerID: "B", isVisible: true, png: nil)]
        }, crop: { image, _ in
            if image == Data([2]) && failure == .crop { throw Failure.crop }
            return image
        })
    }
    func apply(_ incoming: Batch) throws {
        try queue.write { db in try incoming.replace(scoreID: 1, in: db) }
    }
    func snapshot() throws -> AnnotationSnapshot { try store.loadCurrent(scoreID: 1) }
    func unchanged(_ expected: AnnotationSnapshot) throws {
        let actual = try snapshot()
        precondition(actual == expected)
    }
    let original = try batch()
    try apply(original)
    let initial = try snapshot()
    precondition(initial.layers.count == 4 && initial.images.count == 2 && initial.drawings.count == 1)
    precondition(initial.marks.first?.layerID == initial.layers.first(where: { $0.name == "Words" })?.id)
    try apply(Batch())
    try apply(original)
    try unchanged(initial)
    for failure in [Failure.page, .archive, .crop] {
        do {
            try apply(batch(failure))
            preconditionFailure("Accepted incomplete backup")
        } catch is Failure {}
        try unchanged(initial)
    }
    let invalid = try ForScoreLibrary(plist: .dict(["A.pdf|1|textAnnotations": .array([.dict([:])])]))
    precondition(invalid.invalidTextScores.contains(filename))

    var replacement = original
    replacement.layers[1].marks[0].content = "New"
    // Older installs have no record of which import the user edited.
    try queue.write { db in try db.execute(sql: "DELETE FROM forScoreImportBaseline") }
    do {
        try apply(replacement)
        preconditionFailure("Unknown pre-upgrade layers were overwritten")
    } catch is PlistError {}
    try apply(original)
    try unchanged(initial)
    try queue.write { db in
        try db.execute(sql: """
            CREATE TRIGGER failImport BEFORE INSERT ON annotationMark
            BEGIN SELECT RAISE(ABORT, 'Interrupted import'); END;
            """)
    }
    do {
        try apply(replacement)
        preconditionFailure("Expected failed write")
    } catch is DatabaseError {}
    try unchanged(initial)
    try queue.write { db in try db.execute(sql: "DROP TRIGGER failImport") }
    try apply(replacement)
    let updated = try snapshot()
    precondition(updated.marks[0].content == "New" && updated.drawings == initial.drawings)
    precondition(updated.layers.count == initial.layers.count)
    let key = DrawingKey(layerID: updated.marks[0].layerID, page: 0)
    for index in 0..<5 {
        var edited = updated
        switch index {
        case 0: edited.drawings[key] = Data([11])
        case 1: edited.marks[0].content = "Local edit"
        case 2: edited.images[key] = Data([22])
        case 3: edited.layers[edited.layers.count - 1].isVisible.toggle()
        default: edited.marks.removeAll()
        }
        let saved = try store.commit(.init(scoreID: 1, sha256: score.sha256, addedAt: score.addedAt), replacing: updated, with: edited).snapshot
        do {
            try apply(original)
            preconditionFailure("Overwrote a local edit")
        } catch is PlistError {}
        try unchanged(saved)
        if index < 4 { _ = try store.commit(.init(scoreID: 1, sha256: score.sha256, addedAt: score.addedAt), replacing: saved, with: updated) }
    }
    print("PASS: import preparation, metadata only, legacy safety, unchanged IDs, rollback and local edits")
}
