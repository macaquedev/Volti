import Foundation
import GRDB

func checkRearrangements() async throws {
    typealias Page = RearrangementPage
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let annotations = AnnotationStore(dbQueue: queue)
    let first = fixturePDF("A", pages: 3)
    let legacy = first + fixturePDF("Private suffix", pages: 1)
    let second = fixturePDF("B", pages: 2)
    let template = fixturePDF("Blank", pages: 1)
    let primaryURL = folder.appendingPathComponent("A.pdf")
    let otherURL = folder.appendingPathComponent("B.pdf")
    try legacy.write(to: primaryURL)
    try second.write(to: otherURL)
    try await store.rescan()
    let scores = try await queue.write { db in
        try db.execute(sql: """
            UPDATE score SET legacyPDFLength = ?, title = 'First', composer = 'Original', pageCount = 3 WHERE filename = 'A.pdf';
            UPDATE score SET pageCount = 2 WHERE filename = 'B.pdf';
            """, arguments: [first.count])
        let rows = try Score.available.order(Column("filename")).fetchAll(db)
        let a = rows[0].id!, b = rows[1].id!
        try db.execute(sql: """
            INSERT INTO annotationLayer (id, scoreID, page, name, isVisible, createdAt, isPDFLayer) VALUES
                (1, ?, NULL, 'Shared', 1, CURRENT_TIMESTAMP, 0), (2, ?, 0, 'PDF', 1, CURRENT_TIMESTAMP, 1),
                (3, ?, 1, 'Hidden', 0, CURRENT_TIMESTAMP, 0), (4, ?, 2, 'Excluded', 1, CURRENT_TIMESTAMP, 0),
                (5, ?, 1, 'Inserted', 1, CURRENT_TIMESTAMP, 0);
            INSERT INTO annotationDrawing VALUES (1, 0, X'0102'), (4, 2, X'03');
            INSERT INTO annotationImage VALUES (2, 0, X'0405');
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour, tinted, textWidth) VALUES
                (1, 1, 'text', 'Wrap', 100, 200, 24, '#010203', NULL, 216),
                (3, 1, 'stamp', 'music.half', 120, 180, 40, '#ABCDEF', 0, NULL),
                (4, 2, 'text', 'Absent', 20, 30, 14, 'red', NULL, NULL),
                (5, 1, 'stamp', 'Note', 500, 300, 16, 'blue', 1, NULL);
            UPDATE score SET composer = 'Current' WHERE filename = 'A.pdf';
            """, arguments: [a, a, a, a, b])
        return rows
    }
    let a = scores[0], b = scores[1]
    let baseline = try annotations.loadCurrent(scoreID: a.id!)
    try checkPageTurns(baseline.marks[0])
    let collision = folder.appendingPathComponent("Parts-1.pdf")
    try template.write(to: collision)
    let insert = Page(source: .score(b, page: 1))
    let turn = Page(source: .score(a, page: 1), rotation: 90)
    let repeatPage = Page(source: .score(a, page: 0))
    let blank = Page(source: .template(template), rotation: -90)
    let sections = [[turn, insert, blank, repeatPage, Page(source: turn.source, rotation: -90), repeatPage],
                    [blank, Page(source: turn.source, rotation: 180)]]
    let saved = try await store.rearrange(a, sections: sections, named: " Parts.PDF ")
    precondition(saved.map(\.filename) == ["Parts-1 2.pdf", "Parts-2.pdf"])
    precondition(saved.map(\.title) == ["Parts-1", "Parts-2"] && saved.map(\.pageCount) == [6, 2])
    precondition(saved.allSatisfy { $0.composer == "Current" && $0.legacyPDFLength == nil })
    func checkPDF(_ score: Score, labels: [String], rotations: [Int]) throws {
        let bytes = try store.pdfSource(for: score).data()
        precondition(bytes.range(of: Data("Private suffix".utf8)) == nil)
        let pdf = try PDFFile(bytes: Array(bytes))
        let pages = try pdf.pages()
        let notes = pages.map { $0.dictionary["Annots"]!.array!.first! }
        precondition(Set(notes.compactMap(\.reference)).count == notes.count)
        precondition(notes.map { pdf.resolve($0).dictionary!["NM"]!.text! } == labels)
        precondition(pages.map { $0.geometry.rotation } == rotations)
    }
    try checkPDF(saved[0], labels: ["A-1", "B-1", "Blank-0", "A-0", "A-1", "A-0"], rotations: [90, 0, 270, 0, 270, 0])
    try checkPDF(saved[1], labels: ["Blank-0", "A-1"], rotations: [270, 180])
    let copy = try annotations.loadCurrent(scoreID: saved[0].id!)
    precondition(Set(copy.layers.compactMap(\.id)).isDisjoint(with: baseline.layers.compactMap(\.id)))
    precondition(copy.layers.filter(\.isPDFLayer).compactMap(\.page).sorted() == [3, 5])
    precondition(copy.layers.filter { !$0.isVisible }.compactMap(\.page).sorted() == [0, 4])
    precondition(copy.layers.filter(\.isScoreLayer).count == 1 && !copy.layers.contains { $0.name == "Excluded" })
    precondition(copy.drawings.count == 2 && copy.drawings.values.allSatisfy { $0 == Data([1, 2]) })
    precondition(copy.images.count == 2 && copy.images.values.allSatisfy { $0 == Data([4, 5]) })
    precondition(copy.marks.count == 5 && copy.marks.filter { $0.content == "Note" }.map(\.page) == [1])
    let text = copy.marks.first { $0.kind == .text && $0.page == 0 }!
    let stamp = copy.marks.first { $0.kind == .stamp && $0.page == 4 }!
    precondition(text.x == 850 && text.y == 75 && text.textWidth == 216 && text.size == 24)
    precondition(text.orientation == MarkOrientation(degrees: 90, scale: 0.75))
    precondition(stamp.x == 135 && stamp.y == 660 && stamp.tinted == false)
    precondition(stamp.orientation == MarkOrientation(degrees: 270, scale: 0.75))
    let restored = try await store.rearrange(saved[0], sections: [[Page(source: .score(saved[0], page: 0), rotation: -90)]], named: "Back")
    let undone = try annotations.loadCurrent(scoreID: restored[0].id!)
    let restoredText = undone.marks.first { $0.kind == .text }!
    precondition(restoredText.x == 100 && restoredText.y == 200 && restoredText.orientation == nil && restoredText.textWidth == 216)
    var edited = copy
    edited.marks[edited.marks.firstIndex(of: text)!].content = "Changed"
    let result = try annotations.commit(.init(scoreID: saved[0].id!, sha256: saved[0].sha256, addedAt: saved[0].addedAt), replacing: copy, with: edited)
    precondition(result.snapshot.marks.filter { $0.content == "Wrap" }.map(\.page) == [4])
    let unaffected = try annotations.loadCurrent(scoreID: a.id!)
    let currentBytes = try [primaryURL, otherURL, collision].map { try Data(contentsOf: $0) }
    precondition(unaffected == baseline && currentBytes == [legacy, second, template])
    print("PASS: divided, interleaved, repeated and rotated originals, metadata, templates, hidden layers, independent ink, images, text and stamps")

    let before = try files.contentsOfDirectory(atPath: folder.path).sorted()
    let count = try await queue.read { try Score.fetchCount($0) }
    func reject(_ invalid: [[Page]], source: Score, name: String = "Failure") async throws {
        let unexpected = try? await store.rearrange(source, sections: invalid, named: name)
        precondition(unexpected == nil, "Invalid rearrangement was published")
        let contents = try files.contentsOfDirectory(atPath: folder.path).sorted()
        let after = try await queue.read { try Score.fetchCount($0) }
        precondition(contents == before && count == after)
    }
    for invalid in [Page(source: .score(a, page: 3)), Page(source: .score(b, page: -1)),
                    Page(source: turn.source, rotation: 45), Page(source: .template(second)),
                    Page(source: .template(Data())), Page(source: repeatPage.source, rotation: 90)] {
        try await reject([[turn], [invalid]], source: a)
    }
    try await reject([], source: a)
    try await reject([[turn], []], source: a)
    try await reject([[turn]], source: a, name: "../invalid")
    // A cached physical source cannot authorize a later input sharing its ID.
    var item = a
    item.bookmarkID = 1
    item.parentScoreID = a.id
    item.parentFilename = a.filename
    item.bookmarkStart = 0
    item.bookmarkEnd = 1
    item.pageCount = 2
    var missing = a
    missing.missingFilename = a.filename
    var deleted = a
    deleted.deletedAt = Date()
    var nested = a
    nested.filename = "subfolder/" + a.filename
    var cached = try Rearrangement(a, in: store)
    _ = try cached.section([turn])
    for invalid in [item, missing, deleted, nested] {
        do {
            _ = try CopySource(invalid, store: store, offset: 0)
            preconditionFailure("Accepted an ineligible copy source")
        } catch let error as CocoaError { precondition(error.code == .fileReadNoSuchFile) }
        do {
            _ = try cached.section([Page(source: .score(invalid, page: 0))])
            preconditionFailure("Reused a cached PDF for an ineligible source")
        } catch let error as CocoaError { precondition(error.code == .fileReadNoSuchFile) }
    }
    try await reject([[blank]], source: item)
    try await reject([[turn], [Page(source: .score(item, page: 0))]], source: a)
    var stale = a
    stale.legacyPDFLength = nil
    try await reject([[blank]], source: stale)
    try await reject([[Page(source: .score(stale, page: 0))]], source: a)
    try first.write(to: otherURL)
    try await reject([[turn], [insert]], source: a)
    try second.write(to: otherURL)
    try first.write(to: primaryURL)
    try await reject([[blank]], source: a)
    try legacy.write(to: primaryURL)
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE deferredFailure(id INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER interrupt AFTER INSERT ON score WHEN NEW.title = 'Failure-2'
            BEGIN INSERT INTO deferredFailure VALUES (-1); END;
            """)
    }
    try await reject(sections, source: a)
    print("PASS: invalid rotations, missing pages, stale files, bad templates, bad ink and deferred transaction failure leave no partial documents")
}

/// Both the anchor and a local text corner must stay on the same PDF points.
private func checkPageTurns(_ original: AnnotationMark) throws {
    let box = CGRect(x: 15, y: 20, width: 542, height: 703)
    for initial in [0, 90, 180, 270] {
        let source = PDFPageGeometry(mediaBox: nil, cropBox: box, rotation: initial)
        for delta in [0, 90, 180, -90, 360] {
            let result = PDFPageGeometry(mediaBox: nil, cropBox: box, rotation: initial + delta)
            let copy = try AnnotationPageCopy(page: 2, rotation: delta, displayedSize: source.displayedSize)
            var placed = original
            copy.place(&placed)
            for offset in [CGPoint.zero, CGPoint(x: 216, y: 43)] {
                let vector = placed.orientation?.vector(offset) ?? offset
                let expected = source.user(CGPoint(x: original.x + offset.x, y: original.y + offset.y))
                let actual = result.user(CGPoint(x: placed.x + vector.x, y: placed.y + vector.y))
                precondition(hypot(actual.x - expected.x, actual.y - expected.y) < 1e-8)
            }
        }
    }
}
