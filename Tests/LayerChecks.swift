import Foundation
import GRDB

private func paper(_ id: Int64) -> AnnotationDocument {
    AnnotationDocument(scoreID: id, sha256: "original", addedAt: Date(timeIntervalSince1970: 123.456789))
}

private func makePapers(_ db: Database, count: Int) throws {
    try db.execute(sql: """
        CREATE TABLE score(id INTEGER PRIMARY KEY, sha256 TEXT, addedAt DATETIME,
                           pageCount INTEGER, deletedAt DATETIME, missingFilename TEXT)
        """)
    for id in 1...count {
        try db.execute(sql: "INSERT INTO score(id, sha256, addedAt, pageCount) VALUES (?, 'original', ?, 10)",
                       arguments: [id, Date(timeIntervalSince1970: 123.456789)])
    }
}

func checkLayers() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    try queue.write { db in
        try makePapers(db, count: 2)
    }
    try migrator.migrate(queue)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE forScoreImportedLayer(layerID INTEGER PRIMARY KEY REFERENCES annotationLayer ON DELETE CASCADE)")
    }
    let store = AnnotationStore(dbQueue: queue)
    let empty = AnnotationSnapshot()
    func assertSaved(_ expected: AnnotationSnapshot, scoreID: Int64 = 1) throws {
        let saved = try store.loadCurrent(scoreID: scoreID)
        precondition(saved == expected)
    }
    func layer(_ id: Int64, _ position: Int, score: Int64 = 1) -> AnnotationLayer {
        AnnotationLayer(id: id, scoreID: score, name: "Layer", position: position, isVisible: true, createdAt: Date())
    }
    func text(_ id: Int64, _ key: DrawingKey) -> AnnotationMark {
        AnnotationMark(id: id, layerID: key.layerID, page: key.page, kind: .text,
                       content: "Pause", x: 12, y: 20, size: 28, colour: "#FF0000")
    }
    func changes() throws -> Int {
        try queue.read { $0.totalChangesCount }
    }
    try assertSaved(empty)
    let ink = Data([1, 2]), image = Data([3, 4])
    let source = DrawingKey(layerID: -1, page: 3)
    let sibling = DrawingKey(layerID: -2, page: 2)
    let draft = AnnotationSnapshot(
        layers: [layer(-1, 1), layer(-2, 0)],
        drawings: [source: ink, sibling: ink], images: [source: image, sibling: image],
        marks: [text(-3, source), text(-4, sibling)])
    let first = try store.commit(paper(1), replacing: empty, with: draft)
    let a = first.layerIDs[-1]!, b = first.layerIDs[-2]!
    precondition(a > 0 && b > 0 && a != b)
    let initial = first.snapshot
    try assertSaved(initial)
    let original = DrawingKey(layerID: a, page: 3)
    let other = DrawingKey(layerID: b, page: 2)
    precondition(initial.layers.map(\.id) == [b, a])
    precondition(initial.drawings == [original: ink, other: ink] && initial.images == [original: image, other: image])
    let originalID = initial.marks[0].id!, otherID = initial.marks[1].id!
    precondition(originalID > 0 && otherID > originalID)
    precondition(initial.marks == [text(originalID, original), text(otherID, other)])
    try queue.write { try $0.execute(sql: "INSERT INTO forScoreImportedLayer VALUES (?)", arguments: [b]) }

    // A different PDF can take the same row without changing any layer.
    let doc = paper(1)
    for change in ["sha256 = 'replacement'", "addedAt = '2020-01-01 00:00:00.000'",
                   "missingFilename = 'A.pdf'", "deletedAt = CURRENT_TIMESTAMP", "pageCount = 0"] {
        try queue.write { try $0.execute(sql: "UPDATE score SET \(change) WHERE id = 1") }
        let count = try changes()
        do {
            _ = try store.loadCurrent(doc)
            preconditionFailure("Entered editing with a stale document")
        } catch ReaderStorage.Conflict.score {}
        do {
            _ = try store.commit(doc, replacing: initial, with: empty)
            preconditionFailure("Cleared another document's layer graph")
        } catch ReaderStorage.Conflict.score {}
        let after = try changes()
        precondition(count == after)
        try assertSaved(initial)
        try queue.write {
            try $0.execute(sql: """
                UPDATE score SET sha256 = ?, addedAt = ?, missingFilename = NULL, deletedAt = NULL,
                                 pageCount = 10 WHERE id = 1
                """, arguments: [doc.sha256, doc.addedAt])
        }
    }
    let checked = try store.loadCurrent(doc)
    precondition(checked == initial)
    print("PASS: stale PDF, reused score ID, missing, deleted and unavailable paper reject entry and commit")

    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: folder) }
    let recovery = AnnotationRecovery(folder: folder)
    func verify(_ expected: AnnotationRecovery.Match, for document: AnnotationDocument = paper(1),
                baseline: AnnotationSnapshot) throws {
        let result = try recovery.find(for: document, baseline: baseline)
        precondition(result == expected)
    }
    let journal = UUID()
    try verify(.none, baseline: initial)
    var interrupted = initial
    interrupted.marks[0].content = "🎼 crescendo"
    interrupted.layers.append(layer(-9, 2))
    interrupted.marks.append(text(-10, DrawingKey(layerID: -9, page: 3)))
    interrupted.drawings[original] = image
    interrupted.images[other] = nil
    try recovery.preserve(interrupted, for: doc, replacing: initial, id: journal)
    try verify(.resume(journal, interrupted), baseline: initial)
    try verify(.conflict, baseline: empty)
    try verify(.conflict, for: .init(scoreID: 1, sha256: "new", addedAt: doc.addedAt), baseline: initial)
    try verify(.conflict, for: .init(scoreID: 1, sha256: doc.sha256, addedAt: Date()), baseline: initial)
    try verify(.none, for: paper(2), baseline: initial)
    try assertSaved(initial)

    // Two failed disconnects never overwrite each other. Retrying a recovered
    // session updates only its own journal and a successful exit consumes it.
    let different = UUID()
    try recovery.preserve(draft, for: doc, replacing: empty, id: different)
    interrupted.marks[0].content = "second interruption"
    try recovery.preserve(interrupted, for: doc, replacing: initial, id: journal)
    try verify(.resume(journal, interrupted), baseline: initial)
    try recovery.remove(for: doc, id: journal)
    try verify(.conflict, baseline: initial)
    try verify(.resume(different, draft), baseline: empty)
    let damaged = folder.appendingPathComponent("1-00000000-0000-0000-0000-000000000000.plist")
    try Data([0]).write(to: damaged)
    try verify(.resume(different, draft), baseline: empty)
    try recovery.remove(for: doc, id: different)
    do {
        _ = try recovery.find(for: doc, baseline: empty)
        preconditionFailure("A damaged journal was silently ignored")
    } catch is DecodingError {}
    try fm.removeItem(at: damaged)
    try verify(.none, baseline: empty)
    try assertSaved(initial)
    print("PASS: disconnected annotation drafts require matching identity and exact checkpoint, recover independently")

    // Saving an unmodified session (including an undo) must not touch SQL rows.
    let before = try changes()
    let unchanged = try store.commit(paper(1), replacing: initial, with: initial)
    let after = try changes()
    precondition(before == after && unchanged.snapshot == initial && unchanged.layerIDs.isEmpty)

    let target = DrawingKey(layerID: b, page: 1)
    var copy = initial
    copy.drawings[target] = ink
    copy.images[target] = image
    copy.marks.append(text(-5, target))
    copy.marks.reverse()
    let copied = try store.commit(paper(1), replacing: initial, with: copy).snapshot
    let afterCopy = try changes()
    precondition(afterCopy - after == 3, "Copy must only insert the drawing, image and new mark")
    let copyID = copied.marks[2].id!
    precondition(copyID > otherID && copied.marks == initial.marks + [text(copyID, target)])
    precondition(copied.drawings == copy.drawings && copied.images == copy.images)
    do {
        _ = try store.commit(paper(1), replacing: initial, with: empty)
        preconditionFailure("Stale tab deleted newer annotations")
    } catch AnnotationStore.CommitError.stale {}
    try assertSaved(copied)
    let cleared = try store.commit(paper(1), replacing: copied, with: initial).snapshot
    precondition(cleared == initial)

    // Reorder and retarget an existing layer without replacing its identity.
    var retargeted = initial
    retargeted.layers[0].position = 1
    retargeted.layers[0].page = other.page
    retargeted.images[other] = ink
    retargeted.drawings[other] = image
    let reordered = try store.commit(paper(1), replacing: initial, with: retargeted)
    precondition(reordered.layerIDs.isEmpty)
    retargeted.layers.reverse() // Ties in position resolve by ascending database ID.
    precondition(reordered.snapshot == retargeted)
    let restored = try store.commit(paper(1), replacing: retargeted, with: initial)
    precondition(restored.snapshot == initial)

    let foreignDraft = AnnotationSnapshot(layers: [layer(-1, 0, score: 2)], marks: [text(-2, source)])
    let foreign = try store.commit(paper(2), replacing: empty, with: foreignDraft).snapshot
    func reject(_ edit: (inout AnnotationSnapshot) -> Void) throws {
        var bad = initial
        edit(&bad)
        do {
            _ = try store.commit(paper(1), replacing: initial, with: bad)
            preconditionFailure("Accepted a duplicate ID or foreign reference")
        } catch AnnotationStore.CommitError.invalid {}
        try assertSaved(initial)
        try assertSaved(foreign, scoreID: 2)
    }
    try reject { $0.layers[0].scoreID = 2 }
    try reject { $0.layers[0].id = foreign.layers[0].id }
    try reject { $0.marks[0].id = foreign.marks[0].id }
    try reject { $0.marks[0].layerID = foreign.layers[0].id! }
    try reject { $0.drawings[DrawingKey(layerID: foreign.layers[0].id!, page: 1)] = ink }
    try reject { $0.marks.append(initial.marks[0]) }
    try reject { $0.layers.append(contentsOf: [layer(-1, 1), layer(-1, 2)]) }

    // Move all content off a deleted layer. Abort after all child writes to test rollback.
    let moved = DrawingKey(layerID: -6, page: 4)
    var edit = initial
    edit.layers.removeLast()
    edit.layers[0].name = "Imported"
    edit.layers[0].isVisible = false
    edit.layers[0].position = 2
    edit.layers.append(layer(-6, 1))
    edit.drawings[moved] = edit.drawings.removeValue(forKey: original)
    edit.images[moved] = edit.images.removeValue(forKey: original)
    edit.marks[0] = text(originalID, moved)
    edit.marks[0].content = "Hold"
    try queue.write { db in
        try db.execute(sql: """
            CREATE TRIGGER reject_delete BEFORE DELETE ON annotationLayer
            BEGIN SELECT RAISE(ABORT, 'Injected delete failure'); END;
            """)
    }
    do {
        _ = try store.commit(paper(1), replacing: initial, with: edit)
        preconditionFailure("Expected transaction rollback")
    } catch let error as DatabaseError {
        precondition(error.message == "Injected delete failure")
    }
    try assertSaved(initial)
    try queue.write { try $0.execute(sql: "DROP TRIGGER reject_delete") }
    let result = try store.commit(paper(1), replacing: initial, with: edit)
    let final = result.snapshot
    let destination = DrawingKey(layerID: result.layerIDs[-6]!, page: moved.page)
    precondition(final.layers.count == 2 && final.layers[1] == edit.layers[0])
    precondition(final.drawings == [other: ink, destination: ink] && final.images == [other: image, destination: image])
    var updated = text(originalID, destination)
    updated.content = "Hold"
    precondition(final.marks == [updated, initial.marks[1]])
    try assertSaved(final)
    let imported = try queue.read { try Int64.fetchAll($0, sql: "SELECT layerID FROM forScoreImportedLayer") }
    precondition(imported == [b])
    let deleted = try store.commit(paper(1), replacing: final, with: empty)
    precondition(deleted.snapshot == empty)
    try assertSaved(empty)
    try assertSaved(foreign, scoreID: 2)
    print("PASS: annotation sessions, copies, moves, IDs, stale tabs, score isolation, rollback and deletion")
    try checkPDFLayers()
    try checkTextBoxes()
    try checkVisiblePage()
    try checkScoreCopies()
}

private func checkPDFLayers() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    try queue.write { db in
        try makePapers(db, count: 2)
    }
    try migrator.migrate(queue, upTo: "reader-last-half")
    try queue.write { db in
        try db.execute(sql: """
            CREATE TABLE forScoreImportedLayer(layerID INTEGER PRIMARY KEY REFERENCES annotationLayer ON DELETE CASCADE);
            INSERT INTO annotationLayer VALUES (1, 1, 0, 'PDF', 0, 0, CURRENT_TIMESTAMP),
                                               (2, 1, NULL, 'PDF', 5, 1, CURRENT_TIMESTAMP);
            INSERT INTO forScoreImportedLayer VALUES (1);
            INSERT INTO annotationDrawing VALUES (1, 0, X'0123');
            INSERT INTO annotationImage VALUES (1, 0, X'4567');
            """)
    }
    try migrator.migrate(queue)
    let store = AnnotationStore(dbQueue: queue)
    let baseline = try store.loadCurrent(scoreID: 1)
    let original = DrawingKey(layerID: 1, page: 0)
    precondition(baseline.layers.map(\.id) == [2, 1] && !baseline.layers.contains(where: \.isPDFLayer))
    precondition(!baseline.layers[1].isVisible && baseline.drawings[original] == Data([1, 35]))
    precondition(baseline.images[original] == Data([69, 103]))

    func pdf(_ id: Int64, score: Int64 = 1, page: Int? = 0) -> AnnotationLayer {
        AnnotationLayer(id: id, scoreID: score, page: page, name: "PDF", position: 10,
                        isVisible: true, createdAt: Date(), isPDFLayer: true)
    }
    var draft = baseline
    draft.layers += [pdf(-1), pdf(-2, page: 1)]
    draft.marks.append(AnnotationMark(id: -3, layerID: -1, page: 0, kind: .text, content: "Cue",
                                     x: 10, y: 20, size: 30, colour: "#000000"))
    let saved = try store.commit(paper(1), replacing: baseline, with: draft)
    let id = saved.layerIDs[-1]!
    precondition(saved.snapshot.layers.map(\.id) == [id, saved.layerIDs[-2], 2, 1])
    precondition(saved.snapshot.marks.first?.layerID == id)
    let markID = saved.snapshot.marks[0].id!
    var edited = saved.snapshot
    edited.layers[0].isVisible = false
    edited.marks[0].content = "Pause"
    let result = try store.commit(paper(1), replacing: saved.snapshot, with: edited)
    precondition(result.snapshot == edited && result.snapshot.marks[0].id == markID)
    precondition(result.snapshot.layers[1].isVisible && result.snapshot.layers[2].isVisible)
    let other = try store.commit(paper(2), replacing: AnnotationSnapshot(), with: AnnotationSnapshot(layers: [pdf(-1, score: 2)]))
    precondition(other.snapshot.layers.first?.isPDFLayer == true)

    // Preceding edits must roll back on a duplicate, a score-wide PDF layer, or invalid page.
    for invalid in [pdf(-4), pdf(-4, page: nil), pdf(-4, page: -1)] {
        var bad = edited
        bad.layers[0].isVisible = true
        bad.layers.append(invalid)
        do {
            _ = try store.commit(paper(1), replacing: edited, with: bad)
            preconditionFailure("Invalid PDF layer saved")
        } catch let error as DatabaseError {
            precondition(error.resultCode == .SQLITE_CONSTRAINT)
        }
        let restored = try store.loadCurrent(scoreID: 1)
        precondition(restored == edited)
    }
    func rejectWrongPage(_ change: (inout AnnotationSnapshot) -> Void) throws {
        var bad = edited
        change(&bad)
        do {
            _ = try store.commit(paper(1), replacing: edited, with: bad)
            preconditionFailure("Accepted PDF layer contents from another page")
        } catch AnnotationStore.CommitError.invalid {}
    }
    let wrong = DrawingKey(layerID: id, page: 1)
    try rejectWrongPage { $0.marks[0].page = 1 }
    try rejectWrongPage { $0.drawings[wrong] = Data([42]) }
    try rejectWrongPage { $0.images[wrong] = Data([43]) }
    let restored = try store.loadCurrent(scoreID: 1)
    let imported = try queue.read { try Int64.fetchAll($0, sql: "SELECT layerID FROM forScoreImportedLayer") }
    precondition(restored == edited && imported == [1])
    print("PASS: PDF layer upgrade, scope, ordering, visibility, IDs, import preservation and rollback")
}

private func checkTextBoxes() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    try queue.write { db in
        try makePapers(db, count: 1)
    }
    try migrator.migrate(queue, upTo: "reader-pdf-layer")
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO annotationLayer(id, scoreID, page, name, createdAt) VALUES (1, 1, 0, 'Layer', CURRENT_TIMESTAMP);
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour) VALUES
                (1, 0, 'text', 'Legacy', 100, 75, 16, '#000000'),
                (1, 0, 'stamp', 'note', 100, 75, 32, '#000000');
            """)
    }
    try migrator.migrate(queue)
    let store = AnnotationStore(dbQueue: queue)
    let before = try store.loadCurrent(scoreID: 1)
    precondition(before.marks.count == 2 && before.marks.allSatisfy { $0.textWidth == nil })
    var draft = before
    draft.marks.append(AnnotationMark(id: -1, layerID: 1, page: 0, kind: .text, content: "",
                                      x: 100, y: 75, size: 21, colour: "#000000", textWidth: 209))
    let blank = try store.commit(paper(1), replacing: before, with: draft).snapshot
    precondition(blank.marks.count == 3 && blank.marks[2].content.isEmpty && blank.marks[2].textWidth == 209)
    var resized = blank
    resized.marks[2].content = "Repeat softly\n\n𝄞  C♯\n"
    resized.marks[2].textWidth = 88.75
    resized.marks[2].x += 40
    _ = try store.commit(paper(1), replacing: blank, with: resized)
    let reopened = try store.loadCurrent(scoreID: 1)
    precondition(reopened == resized && Array(reopened.marks.prefix(2)) == before.marks)
    do {
        _ = try store.commit(paper(1), replacing: blank, with: before)
        preconditionFailure("Stale editor replaced a resized text box")
    } catch AnnotationStore.CommitError.stale {}
    for index in [1, 2] {
        var invalid = reopened
        invalid.marks[index].textWidth = index == 1 ? 100 : 0
        do {
            _ = try store.commit(paper(1), replacing: reopened, with: invalid)
            preconditionFailure("Invalid box width accepted")
        } catch let error as DatabaseError {
            precondition(error.resultCode == .SQLITE_CONSTRAINT)
        }
    }
    let restored = try store.commit(paper(1), replacing: reopened, with: blank)
    precondition(restored.snapshot == blank)
    print("PASS: text migration, blank and multiline boxes, resize, stale writes and stamp preservation")
}

private func checkVisiblePage() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    try queue.write { db in
        try makePapers(db, count: 2)
    }
    try migrator.migrate(queue)
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO annotationLayer(id, scoreID, page, name, position, isVisible, createdAt, isPDFLayer) VALUES
                (1, 1, 3, 'Page',     0, 1, CURRENT_TIMESTAMP, 0),
                (2, 1, 3, 'Hidden',   1, 0, CURRENT_TIMESTAMP, 0),
                (3, 1, NULL, 'Score', 2, 1, CURRENT_TIMESTAMP, 0),
                (4, 1, 3, 'PDF',      0, 1, CURRENT_TIMESTAMP, 1),
                (5, 1, 4, 'Other',    0, 1, CURRENT_TIMESTAMP, 0),
                (6, 2, 3, 'Clone',    0, 1, CURRENT_TIMESTAMP, 0);
            INSERT INTO annotationImage VALUES (1,3,X'01'), (2,3,X'02'), (3,4,X'03'), (4,3,X'04'), (6,3,X'06');
            INSERT INTO annotationDrawing VALUES (2,3,X'02'), (3,3,X'03'), (3,4,X'04'), (5,4,X'05'), (6,3,X'06');
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour) VALUES
                (1,3,'text','Cue', 10,10,16,'#000000'), (3,3,'stamp','Note',10,10,16,'#000000'),
                (2,3,'text','Hidden',0,0,16,'#000000'), (3,4,'text','Other',0,0,16,'#000000'),
                (6,3,'text','Clone',0,0,16,'#000000');
            """)
    }
    let store = AnnotationStore(dbQueue: queue)
    let page = try store.loadCurrent(scoreID: 1, visiblePage: 3)
    precondition(page.layers.map(\.id) == [4, 3, 1])
    precondition(page.images == [DrawingKey(layerID: 1, page: 3): Data([1]), DrawingKey(layerID: 4, page: 3): Data([4])])
    precondition(page.drawings == [DrawingKey(layerID: 3, page: 3): Data([3])])
    precondition(page.marks.map(\.content) == ["Cue", "Note"])
    let clone = try store.loadCurrent(scoreID: 2, visiblePage: 3)
    precondition(clone.layers.map(\.id) == [6] && clone.marks.map(\.content) == ["Clone"])
    let full = try store.loadCurrent(scoreID: 1)
    precondition(full.layers.count == 5 && full.images.count == 4 && full.drawings.count == 4 && full.marks.count == 4)
    let scoped = full.layers.filter { $0.applies(to: 3) }
    precondition(scoped.map(\.id) == [4, 3, 1, 2])
    precondition(scoped.filter(\.isVisible) == page.layers)
    precondition(full.layers.filter { $0.applies(to: 4) }.map(\.id) == [3, 5])
    print("PASS: thumbnail filters attachments by page, score and visibility, preserving paint order")
}

private func checkScoreCopies() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    try queue.write { db in
        try makePapers(db, count: 4)
    }
    try migrator.migrate(queue)
    try queue.write { db in
        try db.execute(sql: """
            CREATE TABLE forScoreImportedLayer(layerID INTEGER PRIMARY KEY REFERENCES annotationLayer ON DELETE CASCADE);
            INSERT INTO annotationLayer(id, scoreID, page, name, position, isVisible, createdAt, isPDFLayer) VALUES
                (1, 1, NULL, 'All', 0, 1, CURRENT_TIMESTAMP, 0),
                (2, 1, 1, 'PDF', 0, 0, CURRENT_TIMESTAMP, 0),
                (3, 1, 1, 'PDF', 0, 1, CURRENT_TIMESTAMP, 1),
                (4, 1, 1, 'Empty', 0, 1, CURRENT_TIMESTAMP, 0);
            INSERT INTO forScoreImportedLayer VALUES (2);
            INSERT INTO annotationDrawing VALUES (1, 0, X'01'), (1, 3, X'02'), (3, 1, X'03');
            INSERT INTO annotationImage VALUES (2, 1, X'04'), (3, 1, X'05');
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour, fontFamily, fontStyle, tinted, textWidth) VALUES
                (3, 1, 'text', 'Cue', 14, 29, 18, '#FFAABB', 'Georgia', 'Italic', NULL, 90.5),
                (1, 3, 'stamp', 'fermata', 10, 23, 30, '#555555', 'Helvetica', 'Regular', 0, NULL),
                (2, 1, 'text', 'Legacy', 1, 9, 22, '#000000', 'Helvetica', 'Bold', NULL, NULL);
            """)
    }

    let store = AnnotationStore(dbQueue: queue)
    let original = try store.loadCurrent(scoreID: 1)
    try queue.write { try AnnotationRecords.copy(from: 1, to: 2, destinations: .init(offset: 0), in: $0) }
    let clone = try store.loadCurrent(scoreID: 2)
    precondition(clone.layers.count == 4 && clone.marks.count == 3)
    precondition(Set(clone.layers.map(\.id)).isDisjoint(with: original.layers.map(\.id)))
    precondition(Set(clone.marks.map(\.id)).isDisjoint(with: original.marks.map(\.id)))
    precondition(clone.layers.map(\.name) == ["PDF", "All", "PDF", "Empty"])
    precondition(clone.layers.map(\.isVisible) == [true, true, false, true])
    precondition(clone.marks.map(\.content) == ["Cue", "fermata", "Legacy"])
    let imported = try queue.read { try Int64.fetchAll($0, sql: "SELECT layerID FROM forScoreImportedLayer") }
    precondition(imported == [2])

    var edited = clone
    edited.marks[0].content = "Clone\nonly"
    edited.drawings[DrawingKey(layerID: clone.layers[1].id!, page: 0)] = Data([9])
    edited.images[DrawingKey(layerID: clone.layers[2].id!, page: 1)] = Data([8])
    _ = try store.commit(paper(2), replacing: clone, with: edited)
    let unchanged = try store.loadCurrent(scoreID: 1)
    precondition(unchanged == original)

    // Merge in reverse ID order, so the edited clone must occupy pages 0...3.
    try queue.write { db in
        try AnnotationRecords.copy(from: 2, to: 3, destinations: .init(offset: 0), in: db)
        try AnnotationRecords.copy(from: 1, to: 3, destinations: .init(offset: 4), in: db)
    }
    let merged = try store.loadCurrent(scoreID: 3)
    precondition(merged.layers.map(\.page) == [1, 5, nil, nil, 1, 1, 5, 5])
    precondition(merged.layers.filter(\.isPDFLayer).map(\.page) == [1, 5])
    precondition(merged.marks.map(\.page) == [1, 3, 1, 5, 7, 5])
    precondition(merged.marks.map(\.content) == ["Clone\nonly", "fermata", "Legacy", "Cue", "fermata", "Legacy"])
    precondition(merged.marks[0].textWidth == 90.5 && merged.marks[0].fontStyle == "Italic")
    precondition(merged.marks[1].tinted == false && merged.marks[2].textWidth == nil)
    precondition(merged.marks.map(\.layerID) == [0, 2, 4, 1, 3, 6].map { merged.layers[$0].id! })
    func key(_ layer: Int, _ page: Int) -> DrawingKey { DrawingKey(layerID: merged.layers[layer].id!, page: page) }
    precondition(merged.drawings == [key(2, 0): Data([9]), key(2, 3): Data([2]), key(0, 1): Data([3]),
                                     key(3, 4): Data([1]), key(3, 7): Data([2]), key(1, 5): Data([3])])
    precondition(merged.images == [key(4, 1): Data([8]), key(0, 1): Data([5]), key(6, 5): Data([4]), key(1, 5): Data([5])])

    // A conflicting PDF page in the second source must undo both copies.
    do {
        try queue.write { db in
            try AnnotationRecords.copy(from: 1, to: 4, destinations: .init(offset: 0), in: db)
            try AnnotationRecords.copy(from: 2, to: 4, destinations: .init(offset: 0), in: db)
        }
        preconditionFailure("Overlapping PDF layers should abort the entire merge")
    } catch let error as DatabaseError { precondition(error.resultCode == .SQLITE_CONSTRAINT) }
    for (source, offset) in [(Int64(4), 0), (1, -1), (1, Int.max), (99, 0)] {
        do {
            try queue.write { try AnnotationRecords.copy(from: source, to: 4, destinations: .init(offset: offset), in: $0) }
            preconditionFailure("Invalid copy should be rejected")
        } catch AnnotationStore.CommitError.invalid {}
    }
    do {
        try queue.write { db in
            try db.execute(sql: "INSERT INTO annotationImage VALUES (3, 2, X'FF')")
            try AnnotationRecords.copy(from: 1, to: 4, destinations: .init(offset: 4), in: db)
        }
        preconditionFailure("A PDF layer cannot have content on a different page")
    } catch AnnotationStore.CommitError.invalid {}
    let empty = try store.loadCurrent(scoreID: 4)
    precondition(empty == AnnotationSnapshot())
    try queue.write { try $0.execute(sql: "DELETE FROM score WHERE id IN (1, 2)") }
    let retained = try store.loadCurrent(scoreID: 3)
    precondition(retained == merged)
    print("PASS: independent annotation clone, reversed merge, physical offsets, PDF scope, complete marks and rollback")
}
