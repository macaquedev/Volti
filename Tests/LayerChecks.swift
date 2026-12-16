import Foundation
import GRDB

func checkLayers() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES (1), (2);")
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
    let first = try store.commit(scoreID: 1, replacing: empty, with: draft)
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

    // Saving an unmodified session (including an undo) must not touch SQL rows.
    let before = try changes()
    let unchanged = try store.commit(scoreID: 1, replacing: initial, with: initial)
    let after = try changes()
    precondition(before == after && unchanged.snapshot == initial && unchanged.layerIDs.isEmpty)

    let target = DrawingKey(layerID: b, page: 1)
    var copy = initial
    copy.drawings[target] = ink
    copy.images[target] = image
    copy.marks.append(text(-5, target))
    copy.marks.reverse()
    let copied = try store.commit(scoreID: 1, replacing: initial, with: copy).snapshot
    let afterCopy = try changes()
    precondition(afterCopy - after == 3, "Copy must only insert the drawing, image and new mark")
    let copyID = copied.marks[2].id!
    precondition(copyID > otherID && copied.marks == initial.marks + [text(copyID, target)])
    precondition(copied.drawings == copy.drawings && copied.images == copy.images)
    do {
        _ = try store.commit(scoreID: 1, replacing: initial, with: empty)
        preconditionFailure("Stale tab deleted newer annotations")
    } catch AnnotationStore.CommitError.stale {}
    try assertSaved(copied)
    let cleared = try store.commit(scoreID: 1, replacing: copied, with: initial).snapshot
    precondition(cleared == initial)

    // Reorder and retarget an existing layer without replacing its identity.
    var retargeted = initial
    retargeted.layers[0].position = 1
    retargeted.layers[0].page = other.page
    retargeted.images[other] = ink
    retargeted.drawings[other] = image
    let reordered = try store.commit(scoreID: 1, replacing: initial, with: retargeted)
    precondition(reordered.layerIDs.isEmpty)
    retargeted.layers.reverse() // Ties in position resolve by ascending database ID.
    precondition(reordered.snapshot == retargeted)
    let restored = try store.commit(scoreID: 1, replacing: retargeted, with: initial)
    precondition(restored.snapshot == initial)

    let foreignDraft = AnnotationSnapshot(layers: [layer(-1, 0, score: 2)], marks: [text(-2, source)])
    let foreign = try store.commit(scoreID: 2, replacing: empty, with: foreignDraft).snapshot
    func reject(_ edit: (inout AnnotationSnapshot) -> Void) throws {
        var bad = initial
        edit(&bad)
        do {
            _ = try store.commit(scoreID: 1, replacing: initial, with: bad)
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
        _ = try store.commit(scoreID: 1, replacing: initial, with: edit)
        preconditionFailure("Expected transaction rollback")
    } catch let error as DatabaseError {
        precondition(error.message == "Injected delete failure")
    }
    try assertSaved(initial)
    try queue.write { try $0.execute(sql: "DROP TRIGGER reject_delete") }
    let result = try store.commit(scoreID: 1, replacing: initial, with: edit)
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
    let deleted = try store.commit(scoreID: 1, replacing: final, with: empty)
    precondition(deleted.snapshot == empty)
    try assertSaved(empty)
    try assertSaved(foreign, scoreID: 2)
    print("PASS: annotation sessions, copies, moves, IDs, stale tabs, score isolation, rollback and deletion")
    try checkPDFLayers()
    try checkTextBoxes()
    try checkVisiblePage()
}

private func checkPDFLayers() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES (1), (2);")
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
    let saved = try store.commit(scoreID: 1, replacing: baseline, with: draft)
    let id = saved.layerIDs[-1]!
    precondition(saved.snapshot.layers.map(\.id) == [id, saved.layerIDs[-2], 2, 1])
    precondition(saved.snapshot.marks.first?.layerID == id)
    let markID = saved.snapshot.marks[0].id!
    var edited = saved.snapshot
    edited.layers[0].isVisible = false
    edited.marks[0].content = "Pause"
    let result = try store.commit(scoreID: 1, replacing: saved.snapshot, with: edited)
    precondition(result.snapshot == edited && result.snapshot.marks[0].id == markID)
    precondition(result.snapshot.layers[1].isVisible && result.snapshot.layers[2].isVisible)
    let other = try store.commit(scoreID: 2, replacing: AnnotationSnapshot(), with: AnnotationSnapshot(layers: [pdf(-1, score: 2)]))
    precondition(other.snapshot.layers.first?.isPDFLayer == true)

    // Preceding edits must roll back on a duplicate, a score-wide PDF layer, or invalid page.
    for invalid in [pdf(-4), pdf(-4, page: nil), pdf(-4, page: -1)] {
        var bad = edited
        bad.layers[0].isVisible = true
        bad.layers.append(invalid)
        do {
            _ = try store.commit(scoreID: 1, replacing: edited, with: bad)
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
            _ = try store.commit(scoreID: 1, replacing: edited, with: bad)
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
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES (1)")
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
    let blank = try store.commit(scoreID: 1, replacing: before, with: draft).snapshot
    precondition(blank.marks.count == 3 && blank.marks[2].content.isEmpty && blank.marks[2].textWidth == 209)
    var resized = blank
    resized.marks[2].content = "Repeat softly\n\n𝄞  C♯\n"
    resized.marks[2].textWidth = 88.75
    resized.marks[2].x += 40
    _ = try store.commit(scoreID: 1, replacing: blank, with: resized)
    let reopened = try store.loadCurrent(scoreID: 1)
    precondition(reopened == resized && Array(reopened.marks.prefix(2)) == before.marks)
    do {
        _ = try store.commit(scoreID: 1, replacing: blank, with: before)
        preconditionFailure("Stale editor replaced a resized text box")
    } catch AnnotationStore.CommitError.stale {}
    for index in [1, 2] {
        var invalid = reopened
        invalid.marks[index].textWidth = index == 1 ? 100 : 0
        do {
            _ = try store.commit(scoreID: 1, replacing: reopened, with: invalid)
            preconditionFailure("Invalid box width accepted")
        } catch let error as DatabaseError {
            precondition(error.resultCode == .SQLITE_CONSTRAINT)
        }
    }
    let restored = try store.commit(scoreID: 1, replacing: reopened, with: blank)
    precondition(restored.snapshot == blank)
    print("PASS: text migration, blank and multiline boxes, resize, stale writes and stamp preservation")
}

private func checkVisiblePage() throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES (1), (2)")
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
    print("PASS: thumbnail filters attachments by page, score and visibility, preserving paint order")
}
