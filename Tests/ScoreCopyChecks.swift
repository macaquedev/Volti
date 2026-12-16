import Foundation
import GRDB

func fixturePDF(_ name: String, pages: Int) -> Data {
    var writer = PDFUpdate()
    let root = writer.reserve()
    var kids: [PDFValue] = []
    for i in 0..<pages {
        let note = writer.add(.dictionary(PDFDictionary([
            "Type": .name("Annot"), "Subtype": .name("Text"), "NM": .text("\(name)-\(i)"),
            "Rect": .rect(CGRect(x: 20, y: 20, width: 30, height: 30))
        ])))
        let page = writer.add(.dictionary(PDFDictionary([
            "Type": .name("Page"), "Parent": .reference(root), "Annots": .array([.reference(note)]),
            "MediaBox": .rect(CGRect(x: 0, y: 0, width: 600, height: 800))
        ])))
        kids.append(.reference(page))
    }
    writer.replace(root, with: .dictionary(PDFDictionary([
        "Type": .name("Pages"), "Kids": .array(kids), "Count": .integer(pages)
    ])))
    let catalog = writer.add(.dictionary(PDFDictionary(["Type": .name("Catalog"), "Pages": .reference(root)])))
    return writer.serialized(trailer: PDFDictionary(["Root": .reference(catalog)]))
}

func checkScoreCopies() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".pdf") }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let annotations = AnnotationStore(dbQueue: queue)
    let original = fixturePDF("A", pages: 3)
    // A later revision contains another complete PDF. Merge must read only the verified base.
    let legacy = original + fixturePDF("Wrong", pages: 1)
    let second = fixturePDF("B", pages: 5)
    try legacy.write(to: url("A"))
    try second.write(to: url("B"))
    try await store.rescan()
    let selected = try await queue.write { db in
        try db.execute(sql: """
            UPDATE score SET legacyPDFLength = ?, title = 'Edited', composer = 'Composer', rating = 4,
                marginZoom = 1.25, coverPage = 2, midiProgram = 9, lastPage = 1, dropboxFileID = 'remote'
                WHERE filename = 'A.pdf';
            INSERT INTO annotationLayer(scoreID, page, name, createdAt, isPDFLayer)
                SELECT id, 1, title, CURRENT_TIMESTAMP, 1 FROM score;
            INSERT INTO annotationDrawing(layerID, page, data) SELECT id, 1, X'0102' FROM annotationLayer;
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour, textWidth)
                SELECT id, 1, 'text', name, 10, 20, 30, 'black', 170 FROM annotationLayer;
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour)
                SELECT id, 1, 'stamp', 'stamp', 10, 20, 30, 'red' FROM annotationLayer;
            """, arguments: [original.count])
        return try Score.available.order(Column("filename")).fetchAll(db)
    }
    let a = selected[0], b = selected[1]
    try await checkOriginalPDFs(a, b, store: store, original: original, second: second)
    let baseline = try annotations.loadCurrent(scoreID: a.id!)
    // Simulate metadata edited after selecting the source but before publication.
    try await queue.write { db in try db.execute(sql: "UPDATE score SET rating = 5") }
    async let concurrent: Void = store.rescan()
    try await store.duplicate([a])
    try await concurrent
    let clone = try await queue.read { try Score.available.filter(Column("filename") == "A 2.pdf").fetchOne($0)! }
    let cloneBytes = try Data(contentsOf: url("A 2"))
    precondition(cloneBytes == legacy && clone.legacyPDFLength == Int64(original.count))
    precondition(clone.title == "Edited" && clone.composer == "Composer" && clone.rating == 5)
    precondition(clone.marginZoom == 1.25 && clone.coverPage == 2 && clone.midiProgram == 9)
    precondition(clone.dropboxFileID == nil && clone.lastPage == 0)
    let copied = try annotations.loadCurrent(scoreID: clone.id!)
    precondition(copied.drawings.count == 1 && copied.layers.first?.id != baseline.layers.first?.id)
    precondition(copied.marks.map(\.kind) == [.text, .stamp] && copied.marks[0].textWidth == 170)
    // Interleave a save and a same-hash clone between two different bookmarks.
    let items: [PDFExportItem] = [.score(clone, pages: 0..<1), .placeholder("Cue"), .score(a),
                                  .score(clone, pages: 1..<2), .score(clone)]
    var snapshots = PDFExportSnapshots(items: items, store: annotations)
    let first = try await snapshots.next(scoreID: clone.id!)
    precondition(first.first && first.snapshot == copied)
    try await queue.write { db in
        try db.execute(sql: "UPDATE annotationMark SET content = 'changed' WHERE id = ?", arguments: [copied.marks[0].id])
    }
    let independent = try await snapshots.next(scoreID: a.id!)
    precondition(independent.first && independent.snapshot == baseline)
    for _ in 0..<2 {
        let occurrence = try await snapshots.next(scoreID: clone.id!)
        precondition(occurrence.snapshot == copied, "A later bookmark mixed in a concurrent save")
        precondition(!occurrence.first)
    }
    var later = PDFExportSnapshots(items: [.score(clone)], store: annotations)
    let updated = try await later.next(scoreID: clone.id!)
    precondition(updated.first && updated.snapshot.marks[0].content == "changed")
    print("PASS: repeated score and bookmark exports share a snapshot, independent clones and future exports do not")
    let unchanged = try annotations.loadCurrent(scoreID: a.id!)
    precondition(unchanged == baseline)
    let merged = try await store.merge([b, a], title: " Concert.pdf ")
    precondition(merged.title == "Concert" && merged.pageCount == 8 && merged.legacyPDFLength == nil)
    let pdf = try PDFFile(url: store.fileURL(for: merged))
    let ids = try pdf.pages().map { page in
        pdf.resolve(page.dictionary["Annots"]?.array?.first).dictionary?["NM"]?.text
    }
    precondition(ids == ["B-0", "B-1", "B-2", "B-3", "B-4", "A-0", "A-1", "A-2"])
    let joined = try annotations.loadCurrent(scoreID: merged.id!)
    precondition(joined.marks.map(\.page) == [1, 1, 6, 6] && joined.marks[2].content == "Edited")
    precondition(Set(joined.drawings.keys.map(\.page)) == [1, 6])
    let firstBytes = try Data(contentsOf: url("A")), secondBytes = try Data(contentsOf: url("B"))
    precondition(firstBytes == legacy && secondBytes == second)
    print("PASS: byte-exact independent clone, legacy base, selected merge order, foreign and native annotations")

    // A hidden clone owns its name until the identical original returns.
    try FileManager.default.removeItem(at: url("A 2"))
    try await store.rescan()
    try await store.duplicate([a])
    precondition(FileManager.default.fileExists(atPath: url("A 3").path))
    try cloneBytes.write(to: url("A 2"))
    try await store.rescan()
    let recovered = try await queue.read { try Score.available.filter(Column("filename") == "A 2.pdf").fetchOne($0) }
    precondition(recovered?.id == clone.id)

    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    try Data("replaced".utf8).write(to: url("A"), options: .atomic)
    do {
        try await store.duplicate([b, a])
        preconditionFailure("Stale clone should fail")
    } catch CocoaError.fileReadUnknown {}
    do {
        try await store.merge([b, a], title: "Stale")
        preconditionFailure("Stale merge should fail")
    } catch CocoaError.fileReadUnknown {}
    try legacy.write(to: url("A"), options: .atomic)
    try await store.rescan()
    // Defer failure until COMMIT, after the files have been published.
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE failCopy (scoreID INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER rejectCopy AFTER INSERT ON score BEGIN INSERT INTO failCopy VALUES (-1); END;
            """)
    }
    async let refresh: Void = store.rescan()
    do {
        try await store.duplicate([a, b])
        preconditionFailure("Clone should roll back")
    } catch is DatabaseError {}
    do {
        try await store.merge([a, b], title: "Concert")
        preconditionFailure("Merge should roll back")
    } catch is DatabaseError {}
    try await refresh
    try await store.rescan()
    let after = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    let count = try await queue.read { try Score.fetchCount($0) }
    precondition(after == before && count == 5)
    print("PASS: failed clone batch and merge remove their own files and roll back all database changes")

    let operation = ScoreMerge(result: merged, originals: [b, a])
    precondition(ScoreMerge.Disposition.ask.effective(preventsDeleting: false) == .ask)
    precondition(ScoreMerge.Disposition.keep.effective(preventsDeleting: false) == .keep)
    precondition(ScoreMerge.Disposition.delete.effective(preventsDeleting: true) == .keep)
    precondition(ScoreMerge.Disposition.delete.effective(preventsDeleting: false) == .delete)
    do {
        try await store.moveToTrash([b, merged], preserving: merged)
        preconditionFailure("Never remove a merged result")
    } catch CocoaError.fileReadUnknown {}
    let concert = try Data(contentsOf: url("Concert"))
    try Data("wrong".utf8).write(to: url("Concert"))
    do {
        try await store.moveToTrash(operation.originals, preserving: operation.result)
        preconditionFailure("Never remove inputs of stale merged result")
    } catch CocoaError.fileReadUnknown {}
    try concert.write(to: url("Concert"))
    try Data("stale".utf8).write(to: url("A"))
    do {
        try await store.moveToTrash(operation.originals, preserving: operation.result)
        preconditionFailure("Never remove stale inputs")
    } catch CocoaError.fileReadUnknown {}
    let safeB = try Data(contentsOf: url("B"))
    precondition(safeB == second)
    try legacy.write(to: url("A"))
    try await store.moveToTrash(operation.originals, preserving: operation.result)
    let active = try await queue.read { try Score.available.fetchAll($0) }
    precondition(active.contains(where: { $0.id == merged.id }) && !active.contains(where: { $0.id == a.id || $0.id == b.id }))
    print("PASS: merge Keep/Delete policy, stale input, stale output, protected destination and originals-only trash")
}

private func checkOriginalPDFs(_ a: Score, _ b: Score, store: ScoreStore, original: Data, second: Data) async throws {
    let selection = OriginalPDFBatch([b, a], in: store)
    async let first = selection.files()
    async let other = selection.files()
    let (files, simultaneous) = try await (first, other)
    precondition(files.map(\.filename) == [b.filename, a.filename])
    precondition(files.map(\.data) == [second, original] && simultaneous.map(\.data) == [second, original])
    let standalone = try await OriginalPDFBatch([a], in: store).files()
    precondition(standalone.count == 1 && standalone[0].data == original)

    func reject(_ batch: OriginalPDFBatch) async throws {
        do {
            _ = try await batch.files()
            preconditionFailure("An invalid selection was published")
        } catch is CocoaError {}
    }

    let url = store.fileURL(for: b)
    let removed = OriginalPDFBatch([a, b], in: store)
    try FileManager.default.removeItem(at: url)
    try await reject(removed)
    var replacement = second
    replacement[replacement.count - 1] ^= 1
    try replacement.write(to: url)
    try await reject(OriginalPDFBatch([a, b], in: store))
    // All providers for a prepared share serve only the frozen selection,
    // even if a later request fails or a source changes in place.
    let snapshot = try await selection.files()
    precondition(snapshot.map(\.data) == [second, original])
    try second.write(to: url)
    try await reject(removed) // A failed share cannot yield just the remaining items on retry.
    var stale = a
    stale.legacyPDFLength = nil
    try await reject(OriginalPDFBatch([b, stale], in: store))
    var missing = b
    missing.missingFilename = b.filename
    try await reject(OriginalPDFBatch([a, missing], in: store))
    let retried = try await OriginalPDFBatch([a, b], in: store).files()
    precondition(retried.map(\.data) == [original, second])
    print("PASS: original PDF transfers preserve order, legacy prefix and immutable bytes, rejecting entire stale, missing or replaced selections")
}
