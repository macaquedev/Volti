import Foundation
import GRDB

func checkReaderStorage() async throws {
    let queue = try DatabaseQueue()
    var migrator = DatabaseMigrator()
    ReaderMigrations.register(in: &migrator)
    ReaderMigrations.markOrientation(in: &migrator)
    CropBackup.register(in: &migrator)
    ReaderMigrations.halfTurnGuides(in: &migrator)
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE score(id INTEGER PRIMARY KEY, addedAt DATETIME, sha256 TEXT, pageCount INTEGER, deletedAt DATETIME, missingFilename TEXT);
            CREATE TABLE pageFlag(scoreID INTEGER, page INTEGER, createdAt DATETIME, UNIQUE(scoreID, page));
            INSERT INTO score(id, sha256, pageCount) VALUES (1,'original',4), (2,'original',4)
            """)
    }
    try migrator.migrate(queue)
    let a = ReaderStorage(dbQueue: queue), b = ReaderStorage(dbQueue: queue)
    var left = PageAdjustments(), right = PageAdjustments()
    left.crops[0] = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
    left.angles[0] = 3
    right.crops[1] = CGRect(x: -0.2, y: -0.1, width: 0.9, height: 1.1)
    let empty = PageAdjustments()
    _ = try a.commit(.crop(from: empty, to: left), scoreID: 1, sha256: "original")
    let both = try b.commit(.crop(from: empty, to: right), scoreID: 1, sha256: "original").adjustments
    precondition(both.crops[0] == left.crops[0] && both.angles[0] == 3 && both.crops[1] == right.crops[1])

    // A stale batch cannot even partially write when one page has diverged.
    var stale = right
    stale.crops[2] = right.crops[1]
    stale.angles[0] = -5
    do {
        _ = try a.commit(.crop(from: empty, to: stale), scoreID: 1, sha256: "original")
        preconditionFailure("Conflicting page overwritten")
    } catch ReaderStorage.Conflict.crop {}
    let unchanged = try await b.loadPages(scoreID: 1)
    precondition(unchanged.adjustments == both)

    var split = both
    split.splits[0] = 0.5
    _ = try b.commit(.crop(from: both, to: split), scoreID: 1, sha256: "original")
    let cleared = try a.commit(.crop(from: left, to: empty), scoreID: 1, sha256: "original").adjustments
    precondition(cleared.splits[0] == 0.5 && !cleared.isCropped(0) && cleared.crops[1] == right.crops[1])
    _ = try b.commit(.crop(from: right, to: empty), scoreID: 1, sha256: "original")
    let saved = try await b.loadPages(scoreID: 1)
    precondition(saved.adjustments == PageAdjustments(splits: [0: 0.5]))

    let link = PageLink(scoreID: 1, fromPage: 0, fromX: 0.5, fromY: 0.5, toPage: 1, toX: 0.2, toY: 0.3)
    let button = PageButton(scoreID: 1, page: 0, x: 0.1, y: 0.2, action: .note, value: "Pause", label: "!", isRing: false)
    let linked = try a.commit(.addLink(link), scoreID: 1, sha256: "original")
    let marked = try b.commit(.addButton(button), scoreID: 1, sha256: "original")
    precondition(linked.links.count == 1 && marked.links == linked.links && marked.buttons.count == 1)
    // A bookmark reader is only allowed to edit the absolute pages in its span.
    let item = 1..<3
    func reject(_ change: ReaderStorage.Change, range: Range<Int> = 1..<3) throws {
        do {
            _ = try a.commit(change, scoreID: 1, sha256: "original", documentRange: range)
            preconditionFailure("Changed a page outside the item")
        } catch is ReaderStorage.Conflict {}
    }
    try reject(.removeButton(marked.buttons[0]))
    try reject(.removeLink(linked.links[0]))
    try reject(.addButton(button))
    try reject(.addLink(link))
    try reject(.crop(from: empty, to: both))
    for bad in [-1..<1, 1..<1, 1..<5] { try reject(.crop(from: empty, to: right), range: bad) }
    let untouched = try await a.loadPages(scoreID: 1)
    precondition(untouched.adjustments == saved.adjustments && untouched.links == marked.links && untouched.buttons == marked.buttons)
    var inside = right
    inside.angles[2] = 5
    let scoped = try a.commit(.crop(from: empty, to: inside), scoreID: 1, sha256: "original", documentRange: item)
    precondition(scoped.adjustments.crops[1] == right.crops[1] && scoped.adjustments.angles[2] == 5)
    precondition(scoped.adjustments.splits[0] == 0.5)
    _ = try a.commit(.crop(from: inside, to: empty), scoreID: 1, sha256: "original", documentRange: item)

    let withoutButton = try a.commit(.removeButton(marked.buttons[0]), scoreID: 1, sha256: "original")
    precondition(withoutButton.buttons.isEmpty && withoutButton.links == linked.links)
    do {
        _ = try b.commit(.removeButton(marked.buttons[0]), scoreID: 1, sha256: "original")
        preconditionFailure("Deleted stale marker")
    } catch ReaderStorage.Conflict.marker {}
    do {
        _ = try b.commit(.removeLink(linked.links[0]), scoreID: 2, sha256: "original")
        preconditionFailure("Deleted another score's link")
    } catch ReaderStorage.Conflict.marker {}
    let removed = try b.commit(.removeLink(linked.links[0]), scoreID: 1, sha256: "original")
    precondition(removed.links.isEmpty && removed.buttons.isEmpty && removed.adjustments == saved.adjustments)
    let other = try await b.loadPages(scoreID: 2)
    precondition(other.adjustments.isEmpty && other.buttons.isEmpty && other.links.isEmpty)
    do {
        _ = try a.commit(.crop(from: empty, to: left), scoreID: 1, sha256: "replaced")
        preconditionFailure("Changed a replacement score")
    } catch ReaderStorage.Conflict.score {}

    let document = AnnotationDocument(scoreID: 1, sha256: "original", addedAt: Date())
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET addedAt = ? WHERE id = 1", arguments: [document.addedAt])
    }
    try await checkButtonEdits(a, b, document: document, item: item)
    try await checkErasedMarkers(a, b, document: document, item: item)
    try await checkMovedMarkers(a, b, document: document, item: item)
    try await checkHalfTurnGuides(a, b, document: document, item: item)
    for page in item { try await a.setFlag(true, page: page, document: document, documentRange: item) }
    for page in [0, 3] {
        do {
            try await a.setFlag(true, page: page, document: document, documentRange: item)
            preconditionFailure("Flag escaped bookmark range")
        } catch ReaderStorage.Conflict.score {}
    }
    let flagged = try await b.flaggedPages(scoreID: 1)
    precondition(flagged == [1, 2])
    do {
        _ = try a.commit(.crop(from: empty, to: right), scoreID: 1, sha256: "original",
                         addedAt: document.addedAt.addingTimeInterval(1), documentRange: item)
        preconditionFailure("Wrote to a replacement document")
    } catch ReaderStorage.Conflict.score {}
    print("PASS: reader range restricts crop batches, markers and flags to the original parent pages")

    // The full-document Crop editor can deliberately edit the parent outside
    // the entry, but even that request must validate its parent and entry.
    let all = ReaderStorage.Change.crop(from: empty, to: both, scope: .document)
    try reject(all, range: 1..<5)
    let parent = try a.commit(all, scoreID: 1, sha256: document.sha256,
                              addedAt: document.addedAt, documentRange: item)
    precondition(parent.adjustments.crops == both.crops && parent.adjustments.splits[0] == 0.5)
    do {
        _ = try a.commit(all, scoreID: 1, sha256: document.sha256,
                         addedAt: document.addedAt.addingTimeInterval(1), documentRange: item)
        preconditionFailure("Crop editor bypassed document validation")
    } catch ReaderStorage.Conflict.score {}
    print("PASS: explicit full-document crop from an item validates identity and preserves splits")

    // Simultaneous writers start from the same baseline, and both commits survive.
    async let writeA = Task.detached { [left] in
        try a.commit(.crop(from: empty, to: left), scoreID: 2, sha256: "original")
    }.value
    async let writeB = Task.detached { [right] in
        try b.commit(.crop(from: empty, to: right), scoreID: 2, sha256: "original")
    }.value
    _ = try await (writeA, writeB)
    let merged = try await a.loadPages(scoreID: 2)
    precondition(merged.adjustments == both)
    print("PASS: concurrent page edits, stale batch rollback, split retention, marker snapshots and identity")
}

private func checkButtonEdits(_ a: ReaderStorage, _ b: ReaderStorage, document: AnnotationDocument,
                              item: Range<Int>) async throws {
    func commit(_ change: ReaderStorage.Change, using storage: ReaderStorage,
                range: Range<Int>? = nil, generation: Date? = nil) throws -> [PageButton] {
        try storage.commit(change, scoreID: document.scoreID, sha256: document.sha256,
                           addedAt: generation ?? document.addedAt, documentRange: range).buttons
    }
    func reject(_ change: ReaderStorage.Change, range: Range<Int>? = nil) throws {
        do {
            _ = try commit(change, using: b, range: range)
            preconditionFailure("Accepted a stale or redirected button edit")
        } catch ReaderStorage.Conflict.marker {}
    }

    let draft = PageButton(scoreID: document.scoreID, page: item.lowerBound, x: 0.3, y: 0.7,
                           action: .note, value: "Pause", label: "!", isRing: false)
    let original = try commit(.addButton(draft), using: a, range: item)[0]
    let other = try commit(.addButton(draft), using: b)[1]
    var edited = original
    edited.action = .nextScore
    edited.value = ""
    edited.label = "Next"
    edited.isRing = true
    let change = ReaderStorage.Change.updateButton(from: original, to: edited)
    try reject(change, range: 0..<1)
    do {
        _ = try commit(change, using: b, generation: document.addedAt.addingTimeInterval(1))
        preconditionFailure("Button edit reached a replacement document")
    } catch ReaderStorage.Conflict.score {}
    for mutate: (inout PageButton) -> Void in [
        { $0.id = nil }, { $0.id = other.id }, { $0.scoreID = 2 }, { $0.page += 1 },
        { $0.x = 0.8 }, { $0.y = 0.6 }
    ] {
        var moved = edited
        mutate(&moved)
        try reject(.updateButton(from: original, to: moved))
    }
    // SQLite can ignore a write without raising an SQL error. The editor must
    // never report success for a save or deletion skipped by a trigger.
    try await a.dbQueue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER skipButtonAdd BEFORE INSERT ON pageButton BEGIN SELECT RAISE(IGNORE); END;
            CREATE TEMP TRIGGER skipButtonEdit BEFORE UPDATE ON pageButton BEGIN SELECT RAISE(IGNORE); END;
            CREATE TEMP TRIGGER skipButtonDelete BEFORE DELETE ON pageButton BEGIN SELECT RAISE(IGNORE); END;
            """)
    }
    for skipped in [change, .removeButton(original), .addButton(draft)] {
        do {
            _ = try commit(skipped, using: a, range: item)
            preconditionFailure("Reported success for a skipped button write")
        } catch ReaderStorage.Conflict.marker {
        } catch is RecordError {
            // GRDB also rejects updates that match no row.
        }
    }
    try await a.dbQueue.write { db in
        try db.execute(sql: "DROP TRIGGER skipButtonAdd; DROP TRIGGER skipButtonEdit; DROP TRIGGER skipButtonDelete")
    }
    let updated = try commit(change, using: a, range: item)
    precondition(updated == [edited, other])
    try reject(change)
    try reject(.removeButton(original))
    let reloaded = try await b.loadPages(scoreID: document.scoreID)
    precondition(reloaded.buttons == updated)
    let remaining = try commit(.removeButton(edited), using: b, range: item)
    precondition(remaining == [other])
    try reject(.updateButton(from: edited, to: original))
    _ = try commit(.removeButton(other), using: a)
    print("PASS: scoped button settings preserve placement, reject stale edits and protect sibling markers")
}

private func checkHalfTurnGuides(_ a: ReaderStorage, _ b: ReaderStorage,
                                 document: AnnotationDocument, item: Range<Int>) async throws {
    typealias Change = ReaderStorage.Change
    func commit(_ change: Change, range: Range<Int>? = nil) throws -> ReaderStorage.Pages {
        try a.commit(change, scoreID: document.scoreID, sha256: document.sha256,
                     addedAt: document.addedAt, documentRange: range)
    }
    func reject(_ change: Change, range: Range<Int>? = nil) throws {
        switch Result(catching: { try commit(change, range: range) }) {
        case .failure(let error) where error is ReaderStorage.Conflict: break
        case .failure(let error): throw error
        case .success: preconditionFailure("Accepted stale or invalid divider drag")
        }
    }
    let baseline = try await a.loadPages(scoreID: document.scoreID)
    let key = LastPosition(page: item.lowerBound, half: 0)
    let lower = LastPosition(page: key.page, half: 1)
    let initial = Change.halfTurnGuide(key, adjustments: baseline.adjustments, from: nil, to: 0.65)
    try reject(initial, range: 2..<4)
    try reject(.halfTurnGuide(lower, adjustments: baseline.adjustments, from: nil, to: 0.25))
    for value: CGFloat in [0, -1, 1.01, .nan, .infinity] {
        try reject(.halfTurnGuide(key, adjustments: baseline.adjustments, from: nil, to: value))
    }
    // The Item's first page is the parent's second. Another PDF with identical bytes is independent.
    _ = try commit(initial, range: item)
    let parent = try await b.loadPages(scoreID: document.scoreID)
    let other = try await b.loadPages(scoreID: 2)
    precondition(parent.halfTurnGuides == [key: 0.65] && other.halfTurnGuides.isEmpty)
    try reject(initial)
    try reject(.halfTurnGuide(key, adjustments: baseline.adjustments, from: 0.5, to: nil))
    var split = baseline.adjustments
    split.splits[key.page] = 0.5
    _ = try commit(.crop(from: baseline.adjustments, to: split))
    try reject(.halfTurnGuide(key, adjustments: baseline.adjustments, from: 0.65, to: 0.8))
    let moved = try commit(.halfTurnGuide(lower, adjustments: split, from: nil, to: 0.35), range: item)
    precondition(moved.halfTurnGuides == [key: 0.65, lower: 0.35])
    var hidden = split
    hidden.crops[key.page] = CGRect(x: 0, y: 0, width: 1, height: 0.4)
    _ = try commit(.crop(from: split, to: hidden))
    try reject(.halfTurnGuide(lower, adjustments: split, from: 0.35, to: 0.3))
    try reject(.halfTurnGuide(lower, adjustments: hidden, from: 0.35, to: 0.3))
    _ = try commit(.crop(from: hidden, to: split))
    let changed = try commit(.halfTurnGuide(lower, adjustments: split, from: 0.35, to: 0.58))
    precondition(changed.halfTurnGuides == [key: 0.65, lower: 0.58])
    let reset = try commit(.halfTurnGuide(lower, adjustments: split, from: 0.58, to: nil))
    precondition(reset.halfTurnGuides == [key: 0.65])
    _ = try commit(.crop(from: split, to: baseline.adjustments))
    let clear = Change.halfTurnGuide(key, adjustments: baseline.adjustments, from: 0.65, to: nil)
    try await a.dbQueue.write { try $0.execute(sql: "UPDATE score SET sha256 = 'new' WHERE id = 1") }
    let replacement = try await b.loadPages(scoreID: document.scoreID)
    precondition(replacement.halfTurnGuides.isEmpty)
    try reject(clear)
    try await a.dbQueue.write { try $0.execute(sql: "UPDATE score SET sha256 = 'original' WHERE id = 1") }
    let cleared = try commit(clear, range: item)
    precondition(cleared.halfTurnGuides.isEmpty && cleared.adjustments == baseline.adjustments)
    print("PASS: parent and Item divider sharing, split halves, reset, stale geometry and document replacement")
}

private func checkErasedMarkers(_ a: ReaderStorage, _ b: ReaderStorage,
                                document: AnnotationDocument, item: Range<Int>) async throws {
    let store = AnnotationStore(dbQueue: a.dbQueue)
    let blank = try store.loadCurrent(document)
    let layer = AnnotationLayer(id: -1, scoreID: 1, name: "Draft", position: 0, isVisible: true, createdAt: document.addedAt)
    let ink = Data([1, 2, 3])
    let draft = AnnotationSnapshot(layers: [layer], drawings: [DrawingKey(layerID: -1, page: 1): ink])
    let button = PageButton(scoreID: 1, page: 1, x: 0.3, y: 0.7, action: .note, value: "Pause", label: "!", isRing: false)
    let link = PageLink(scoreID: 1, fromPage: 1, fromX: 0.1, fromY: 0.1, toPage: 2, toX: 0.4, toY: 0.4)
    func change(_ change: ReaderStorage.Change) throws -> ReaderStorage.Pages {
        try b.commit(change, scoreID: 1, sha256: document.sha256)
    }
    let first = try change(.addButton(button)).buttons[0]
    let second = try change(.addButton(button)).buttons[1]
    let savedLink = try change(.addLink(link)).links[0]
    var staged = ReaderStorage.MarkerDraft()
    for marker in [ReaderStorage.Marker.button(first), .button(second), .link(savedLink)] {
        precondition(staged.stage(.erase, on: marker, isCurrent: { _ in true }))
    }
    // Only marker changes: an unchanged annotation graph still needs a journal.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let recovery = AnnotationRecovery(folder: folder), id = UUID()
    func expect(_ expected: AnnotationRecovery.Match, page: Int = 1, range: Range<Int>? = 1..<3,
                allowDeletion: Bool = true) throws {
        let result = try recovery.find(for: document, baseline: blank) { markers in
            try store.canResume(markers, for: document, page: page, in: range, allowDeletion: allowDeletion)
        }
        precondition(result == expected)
    }
    try recovery.preserve(blank, for: document, replacing: blank, id: id, markers: staged)
    try expect(.resume(id, blank, staged))
    try expect(.conflict, page: 2)
    try expect(.conflict, range: nil)
    try expect(.conflict, range: 1..<2) // Link destination outside this Item.
    try expect(.conflict, allowDeletion: false)
    let unvalidated = try recovery.find(for: document, baseline: blank)
    precondition(unvalidated == .conflict)
    // Movement stays available under the delete restriction.
    var moves = ReaderStorage.MarkerDraft()
    for marker in [ReaderStorage.Marker.button(first), .link(savedLink)] {
        precondition(moves.stage(.move(CGPoint(x: 0.75, y: 0.25)), on: marker, isCurrent: { _ in true }))
    }
    try recovery.preserve(draft, for: document, replacing: blank, id: id, markers: moves)
    try expect(.resume(id, draft, moves), allowDeletion: false)
    let untouched = try store.loadCurrent(document)
    precondition(untouched == blank)

    // Invalid moves, repeated rows and malformed payloads must never restore
    // just the ink part of a mixed interrupted save.
    let file = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first!
    var fields = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
    let entries = fields["markers"] as! [[String: Any]]
    var invalid = entries[0]
    let outOfBounds = ReaderStorage.Marker.Edit.move(CGPoint(x: 1.2, y: 0))
    let data = try PropertyListEncoder().encode(outOfBounds)
    invalid["edit"] = try PropertyListSerialization.propertyList(from: data, format: nil)
    for malformed in [[invalid], entries + [entries[0]], []] {
        fields["markers"] = malformed
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0).write(to: file)
        do {
            _ = try recovery.find(for: document, baseline: blank) { _ in true }
            preconditionFailure("Accepted invalid marker journal")
        } catch CocoaError.fileReadCorruptFile {}
    }
    try recovery.preserve(draft, for: document, replacing: blank, id: id, markers: staged)
    try expect(.resume(id, draft, staged))

    func expectRejection(_ source: AnnotationDocument, range: Range<Int>?) throws {
        do {
            _ = try store.commit(source, replacing: blank, with: draft, markers: staged, documentRange: range)
            preconditionFailure("Committed a stale marker")
        } catch is ReaderStorage.Conflict {}
        let current = try store.loadCurrent(document)
        precondition(current == blank)
    }
    try expectRejection(document, range: nil)
    try expectRejection(document, range: 1..<2) // destination outside this Item
    try expectRejection(.init(scoreID: 1, sha256: "other", addedAt: document.addedAt), range: item)
    try expectRejection(.init(scoreID: 1, sha256: "original", addedAt: document.addedAt.addingTimeInterval(1)), range: item)
    var edited = second
    edited.label = "Changed elsewhere"
    _ = try change(.updateButton(from: second, to: edited))
    try expectRejection(document, range: item)
    try expect(.conflict) // Changed original blocks the entire draft without consuming it.
    let blocked = try Data(contentsOf: file)
    try expect(.conflict)
    let retained = try Data(contentsOf: file)
    precondition(blocked == retained)
    print("PASS: marker-only and mixed recovery, stale rows, permissions, Item scope and malformed journals")
    let afterConflict = try store.currentPages(document)
    precondition(afterConflict.buttons == [first, edited] && afterConflict.links == [savedLink])

    // An ink failure after simulated eraser taps rolls back both marker tables.
    var retry = staged
    retry.retainCurrent { $0 != .button(second) }
    precondition(retry.changes.count == 2)
    try await a.dbQueue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER failInk BEFORE INSERT ON annotationDrawing
            BEGIN SELECT RAISE(ABORT, 'Injected drawing failure'); END;
            """)
    }
    do {
        _ = try store.commit(document, replacing: blank, with: draft, markers: retry, documentRange: item)
        preconditionFailure("Skipped pending drawing")
    } catch let error as DatabaseError { precondition(error.message == "Injected drawing failure") }
    try await a.dbQueue.write { db in try db.execute(sql: "DROP TRIGGER failInk") }
    let intact = try await b.loadPages(scoreID: 1)
    precondition(intact.buttons == [first, edited] && intact.links == [savedLink])
    let saved = try store.commit(document, replacing: blank, with: draft, markers: retry, documentRange: item)
    precondition(saved.snapshot.drawings[DrawingKey(layerID: saved.layerIDs[-1]!, page: 1)] == ink)
    precondition(saved.pages?.buttons == [edited] && saved.pages?.links.isEmpty == true)
    var lastEdit = ReaderStorage.MarkerDraft()
    precondition(lastEdit.stage(.erase, on: .button(edited), isCurrent: { _ in true }))
    do {
        _ = try store.commit(document, replacing: blank, with: blank, markers: lastEdit, documentRange: item)
        preconditionFailure("A stale ink baseline removed a marker")
    } catch AnnotationStore.CommitError.stale {}
    let last = try store.commit(document, replacing: saved.snapshot, with: saved.snapshot,
                                markers: lastEdit, documentRange: item)
    precondition(last.pages?.buttons.isEmpty == true && last.snapshot == saved.snapshot)
    let reopened = try await b.loadPages(scoreID: 1)
    precondition(reopened.buttons.isEmpty && reopened.links.isEmpty && reopened.adjustments == intact.adjustments)
    print("PASS: atomic annotation eraser, scoped buttons and links, stale edit, drawing rollback and marker-only save")
}

private func checkMovedMarkers(_ a: ReaderStorage, _ b: ReaderStorage,
                               document: AnnotationDocument, item: Range<Int>) async throws {
    let store = AnnotationStore(dbQueue: a.dbQueue)
    let baseline = try store.loadCurrent(document)
    func change(_ change: ReaderStorage.Change) throws -> ReaderStorage.Pages {
        try b.commit(change, scoreID: document.scoreID, sha256: document.sha256)
    }
    let button = try change(.addButton(.init(scoreID: 1, page: 1, x: 0.2, y: 0.4, action: .note,
                                           value: "Pause", label: "!", isRing: false))).buttons[0]
    let link = try change(.addLink(.init(scoreID: 1, fromPage: 1, fromX: 0.3, fromY: 0.1,
                                        toPage: 2, toX: 0.4, toY: 0.9))).links[0]
    let source = ReaderStorage.Marker.button(button), jump = ReaderStorage.Marker.link(link)
    func current(_ marker: ReaderStorage.Marker) -> Bool { marker == source || marker == jump }
    var draft = ReaderStorage.MarkerDraft()
    for x: CGFloat in [-0.1, 1.1, .infinity, .nan] {
        precondition(!draft.stage(.move(CGPoint(x: x, y: 0.5)), on: source, isCurrent: current))
    }
    precondition(draft.isEmpty)
    let edge = CGPoint(x: 0, y: 1)
    precondition(draft.stage(.move(edge), on: source, isCurrent: current))
    precondition(!draft.stage(.erase, on: source, isCurrent: current)) // stale presentation
    let shown = draft.displayed(source)!
    precondition(draft.stage(.move(CGPoint(x: button.x, y: button.y)), on: shown, isCurrent: current))
    precondition(draft.isEmpty)
    precondition(draft.stage(.move(edge), on: source, isCurrent: current))
    precondition(draft.stage(.move(CGPoint(x: 0.8, y: 0.7)), on: shown, isCurrent: current))
    precondition(draft.stage(.move(edge), on: jump, isCurrent: current))
    var copy = draft
    let moved = copy.displayed(source)!
    precondition(copy.stage(.erase, on: moved, isCurrent: current))
    precondition(copy.displayed(source) == nil && copy.changes.count == 2)
    let before = try await b.loadPages(scoreID: 1)
    precondition(before.buttons == [button] && before.links == [link])

    func commit(_ changes: ReaderStorage.MarkerDraft, in scope: Range<Int>) throws -> ReaderStorage.Pages {
        try store.commit(document, replacing: baseline, with: baseline, markers: changes, documentRange: scope).pages!
    }
    do { _ = try commit(draft, in: 1..<2); preconditionFailure("Moved across link scope") }
    catch ReaderStorage.Conflict.marker {}
    var changed = button
    changed.label = "New"
    _ = try change(.updateButton(from: button, to: changed))
    do { _ = try commit(draft, in: item); preconditionFailure("Moved a changed button") }
    catch ReaderStorage.Conflict.marker {}
    let rolledBack = try store.currentPages(document)
    precondition(rolledBack.links == [link] && rolledBack.buttons == [changed])
    draft.retainCurrent { $0 == jump }
    precondition(draft.stage(.move(CGPoint(x: 0.8, y: 0.7)), on: .button(changed), isCurrent: { _ in true }))
    let result = try commit(draft, in: item)
    var expectedLink = link
    expectedLink.fromX = 0
    expectedLink.fromY = 1
    changed.x = 0.8
    changed.y = 0.7
    precondition(result.buttons == [changed] && result.links == [expectedLink])
    let reopened = try await b.loadPages(scoreID: 1)
    precondition(reopened.links == result.links && reopened.buttons == result.buttons)
    do { _ = try commit(copy, in: item); preconditionFailure("Removed stale marker") }
    catch ReaderStorage.Conflict.marker {}
    _ = try change(.removeButton(changed))
    _ = try change(.removeLink(expectedLink))
    print("PASS: staged button and link drags, undo-independent endpoints, stale moves, retry and unchanged link destination")
}
