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
    let saved = try await store.rearrange(a, sections: sections, named: " Parts.PDF ", activeID: nil)
    precondition(saved.map(\.filename) == ["Parts-1 2.pdf", "Parts-2.pdf"])
    precondition(saved.map(\.title) == ["Parts-1", "Parts-2"] && saved.map(\.pageCount) == [6, 2])
    precondition(saved.allSatisfy { $0.composer == "Current" && $0.legacyPDFLength == nil })
    let storedDates = try await queue.read { db in
        try saved.map { try Score.fetchOne(db, key: $0.id)?.addedAt }
    }
    precondition(saved.map(\.addedAt) == storedDates,
                 "A new reader must see the same document identity after the library refresh")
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
    let restored = try await store.rearrange(saved[0], sections: [[Page(source: .score(saved[0], page: 0), rotation: -90)]], named: "Back", activeID: nil)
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
        let unexpected = try? await store.rearrange(source, sections: invalid, named: name, activeID: nil)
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
    try await checkRearrangedBookmarks()
}

private func checkRearrangedBookmarks() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let named = try await store.createLibrary(title: "Edited")
    let solo = try await store.createLibrary(title: "Solo")
    try await store.selectLibrary(named)
    let url = folder.appendingPathComponent("Edited.pdf")
    let bytes = fixturePDF("Edited", pages: 4)
    try bytes.write(to: url)
    let id = try await store.registerImported(filenames: [url.lastPathComponent])[0].id!
    let source = try await queue.write { db in
        // The scanner stub does not inspect page counts. Give the parent different metadata.
        try db.execute(sql: """
            UPDATE score SET pageCount = 4, composer = 'Parent', labels = 'Inherited' WHERE id = ?;
            INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt) VALUES
                (?, 'Spot', 0, NULL, CURRENT_TIMESTAMP), (?, 'Pair1', 0, 1, CURRENT_TIMESTAMP),
                (?, 'Pair2', 1, 2, CURRENT_TIMESTAMP), (?, 'Pair3', 2, 3, CURRENT_TIMESTAMP);
            UPDATE score SET composer = 'Source', genres = 'QA Genre', tags = 'QA Tag', labels = NULL
                WHERE parentScoreID = ? AND title = 'Pair1';
            UPDATE score SET composer = 'Page composer' WHERE parentScoreID = ? AND title = 'Spot';
            INSERT INTO library_score(libraryID, itemID)
                SELECT ?, id FROM score WHERE parentScoreID = ? AND title = 'Pair1';
            """, arguments: [id, id, id, id, id, id, id, solo.id, id])
        return try Score.fetchOne(db, key: id)!
    }
    func entries(_ score: Score, library: Int64) async throws -> [String] {
        try await queue.read { db in
            let bookmarks = try PageBookmark.filter(Column("scoreID") == score.id).order(Column("title")).fetchAll(db)
            let children = try Score.filter(Column("parentScoreID") == score.id).fetchAll(db)
            let snapshot = try LibrarySnapshot.load(db)
            let members = snapshot.scores[library]!
            let ids = Set(children.compactMap(\.id) + [score.id!])
            if score.id != source.id {
                let other = library == named.id ? solo.id : named.id
                precondition(snapshot.scores[other, default: []].isDisjoint(with: ids))
            }
            precondition(members.contains(score.id!) && children.count == bookmarks.count)
            return bookmarks.map { bookmark in
                let child = children.first { $0.bookmarkID == bookmark.id }!
                let end = bookmark.endPage ?? bookmark.startPage
                precondition(members.contains(child.id!) && child.title == bookmark.title)
                precondition(child.isItemBookmark == bookmark.isItem && child.documentRange == bookmark.startPage..<(end + 1))
                if child.title.hasPrefix("Spot") {
                    precondition(child.composer == "Page composer", "An Item converted to a Page retains its own metadata")
                }
                if child.title == "Pair1" || child.title == "Pair1 2" {
                    precondition(child.composer == "Source" && child.genres == "QA Genre" && child.tags == "QA Tag")
                    precondition(child.labels == nil && score.labels == "Inherited")
                }
                return "\(bookmark.title) \(bookmark.startPage)-\(end)"
            }
        }
    }
    let before = try await entries(source, library: named.id)
    precondition(before == ["Pair1 0-1", "Pair2 1-2", "Pair3 2-3", "Spot 0-0"])
    func pages(_ score: Score, _ order: [Int]) -> [RearrangementPage] {
        order.map { RearrangementPage(source: .score(score, page: $0)) }
    }
    // [3,1,2] in the editor moves Spot and Pair1, reverses Pair2 and removes Pair3's end.
    let orders = [[2, 0, 1], [1, 2, 3]]
    let copies = try await store.rearrange(source, sections: orders.map { pages(source, $0) }, named: "Map", activeID: named.id)
    precondition(copies.map(\.pageCount) == orders.map(\.count))
    var actual: [[String]] = []
    for (copy, order) in zip(copies, orders) {
        let pdf = try PDFFile(bytes: Array(store.pdfSource(for: copy).data()))
        let labels = try pdf.pages().map { page in
            let annotation = page.dictionary["Annots"]!.array!.first!
            return pdf.resolve(annotation).dictionary!["NM"]!.text!
        }
        precondition(labels == order.map { "Edited-\($0)" })
        actual.append(try await entries(copy, library: named.id))
    }
    // Repeat both mapped endpoints. Only the first occurrence of each supplies a boundary.
    let twice = try await store.rearrange(copies[0], sections: [pages(copies[0], [0, 1, 1, 2, 2])], named: "Repeat", activeID: named.id)
    actual.append(try await entries(twice[0], library: named.id))
    // Collision names are local to the new PDF. Appending the original supplies fresh Items.
    let joined = pages(twice[0], [0, 1, 2, 3, 4]) + pages(source, [0, 1, 2, 3])
    let appended = try await store.rearrange(twice[0], sections: [joined], named: "Appended", activeID: named.id)
    actual.append(try await entries(appended[0], library: named.id))
    let three = try await store.rearrange(twice[0], sections: [joined + pages(copies[0], [0, 1, 2])], named: "Three", activeID: named.id)
    let titles = try await queue.read { db in
        try String.fetchAll(db, sql: "SELECT title FROM pageBookmark WHERE scoreID = ?", arguments: [three[0].id!])
    }
    // Removing bookmarks from an output must not remove their original or sibling entries.
    let output = appended[0]
    let marks = try await queue.read { db in
        try PageBookmark.filter(Column("scoreID") == output.id).fetchAll(db)
    }
    let document = AnnotationDocument(scoreID: output.id!, sha256: output.sha256, addedAt: output.addedAt)
    try await CollectionsStore(dbQueue: queue).deleteBookmarks(marks, for: document, activeID: named.id)
    let cleared = try await entries(output, library: named.id)
    let retained = try await entries(twice[0], library: named.id)
    precondition(cleared.isEmpty && retained == actual[2])
    try await store.selectLibrary(solo)
    let snapshot = try files.contentsOfDirectory(atPath: folder.path).sorted()
    let switched = try? await store.rearrange(source, sections: [pages(source, [0, 1])], named: "Switched", activeID: named.id)
    let afterSwitch = try files.contentsOfDirectory(atPath: folder.path).sorted()
    precondition(switched == nil && snapshot == afterSwitch, "A draft must not publish into a different library")
    let scoped = try await store.rearrange(source, sections: [pages(source, [0, 1, 2, 3])], named: "Solo", activeID: solo.id)
    actual.append(try await entries(scoped[0], library: solo.id))
    try await queue.read { db in
        let members = try LibrarySnapshot.load(db).scores[solo.id]!
        let copies = try Score.filter(Column("parentScoreID") == scoped[0].id).fetchAll(db)
        let originalMembers = members.subtracting(copies.compactMap(\.id) + [scoped[0].id!])
        let pair = try Score.filter(Column("parentScoreID") == id && Column("title") == "Pair1").fetchOne(db)!
        precondition(originalMembers == [pair.id!])
    }
    let after = try await entries(source, library: named.id)
    let unchanged = try Data(contentsOf: url)
    precondition(after == before && unchanged == bytes)
    try await store.selectLibrary(named)
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET addedAt = ? WHERE id = ?", arguments: [source.addedAt.addingTimeInterval(60), id])
    }
    let baseline = try files.contentsOfDirectory(atPath: folder.path).sorted()
    let rows = try await queue.read { try [Score.fetchCount($0), PageBookmark.fetchCount($0)] }
    let blank = RearrangementPage(source: .template(fixturePDF("Blank", pages: 1)))
    do {
        _ = try await store.rearrange(source, sections: [[blank], pages(source, [0, 1])], named: "Stale", activeID: named.id)
        preconditionFailure("Published stale source after identity changed")
    } catch let error as CocoaError where error.code == .fileReadUnknown {}
    let contents = try files.contentsOfDirectory(atPath: folder.path).sorted()
    let remaining = try await queue.read { try [Score.fetchCount($0), PageBookmark.fetchCount($0)] }
    precondition(contents == baseline && remaining == rows)
    let expected = [
        ["Pair1 1-2", "Spot 1-1"],
        ["Pair2 0-1", "Pair3 1-2"],
        ["Pair1 1-3", "Spot 1-1"],
        ["Pair1 1-3", "Pair1 2 5-6", "Pair2 6-7", "Pair3 7-8", "Spot 1-1", "Spot 2 5-5"],
        ["Pair1 0-1"]
    ]
    precondition(actual == expected, "Rearranged bookmarks: \(actual), expected \(expected)")
    precondition(titles.sorted() == ["Pair1", "Pair1 2", "Pair1 3", "Pair2", "Pair3", "Spot", "Spot 2", "Spot 3"])
    print("PASS: bookmark remapping, repeated endpoints, Item metadata, library scope and stale rollback")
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
