import Foundation
import GRDB

let db = try DatabaseQueue()
try db.write {
  try $0.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY, deletedAt DATETIME, missingFilename TEXT); INSERT INTO score(id) VALUES(1),(2)")
}
var migrator = DatabaseMigrator()
CollectionsMigrations.register(in: &migrator)
try migrator.migrate(db)
// This focused harness omits ScoreLibrary's migration and its score dependencies.
try db.write { db in
    try db.execute(sql: """
        ALTER TABLE score ADD COLUMN sha256 TEXT NOT NULL DEFAULT 'current';
        ALTER TABLE score ADD COLUMN addedAt DATETIME NOT NULL DEFAULT '1970-01-01';
        ALTER TABLE score ADD COLUMN pageCount INTEGER NOT NULL DEFAULT 5;
        ALTER TABLE score ADD COLUMN bookmarkID INTEGER REFERENCES pageBookmark(id) ON DELETE CASCADE;
        CREATE TABLE activeLibrary(singleton INTEGER PRIMARY KEY, libraryID INTEGER NOT NULL);
        CREATE TABLE library_setlist(libraryID INTEGER NOT NULL, itemID INTEGER PRIMARY KEY REFERENCES setlist(id) ON DELETE CASCADE);
        """)
}
private func allLibraries(_ list: Setlist) -> SetlistDestination {
    SetlistDestination(list: list, activeID: nil, ownerID: nil)
}
let store = CollectionsStore(dbQueue: db)
let list = try await store.createSetlist(title: "Temporary")
let other = try await store.createSetlist(title: "Other")
try await store.append(scoreIDs: [1, 2, 1], to: allLibraries(list))
try await store.append(scoreIDs: [1], to: allLibraries(other))
try await store.appendPlaceholder("Break", to: list.id!)
let before = try db.read { try SetlistItem.order(Column("id")).fetchAll($0) }
try await store.removeItems([before[2]], from: allLibraries(list))
let after = try db.read { try SetlistItem.order(Column("id")).fetchAll($0) }
let scores = try db.read { try Int.fetchAll($0, sql: "SELECT id FROM score ORDER BY id") }
precondition(after == [before[0], before[1], before[3], before[4]] && scores == [1, 2])
print("PASS: duplicate, other list, placeholder, score and order all retained")
let top = try await store.createSetlist(title: "Top", atTop: true)
precondition(top.position < list.position)
try await store.duplicateSetlist(list)
let sorted = try db.read { try Setlist.order(Column("position")).fetchAll($0) }
precondition(sorted.map(\.title) == ["Top", "Temporary", "Temporary 2", "Other"])
let ids = [list.id!, other.id!]
let folder = try await store.createSetlist(title: "Archive", isFolder: true)
let unfiled = try db.read { try Setlist.fetchAll($0, keys: ids) }
precondition(folder.id != nil && unfiled.allSatisfy { $0.parentID == nil })
try await store.editSetlists(unfiled, title: "ignored", parentID: folder.id)
let grouped = try db.read { try Setlist.fetchAll($0, keys: ids) }
precondition(
  grouped[0].parentID == folder.id && grouped[0].parentID == grouped[1].parentID
    && !grouped.contains { $0.title == "ignored" })
let moved = grouped.first { $0.id == list.id }!
try await store.renameSetlist(folder, to: "Filed")
let filed = try db.read { try Setlist.fetchOne($0, key: folder.id!)! }
precondition(filed.isFolder && filed.title == "Filed")
try await store.renameSetlist(list, to: "  Revised  ")
let renamed = try db.read { try Setlist.fetchOne($0, key: list.id!)! }
precondition(renamed.title == "Revised" && renamed.parentID == moved.parentID && renamed.position == moved.position)
try await store.renameSetlist(renamed, to: "  ")
do {
    try await store.renameSetlist(list, to: "Stale")
    preconditionFailure("A stale rename overwrote a newer title")
} catch CollectionsStore.ItemError.stale {}
let retained = try db.read { try Setlist.fetchOne($0, key: list.id!) }
let renamedEntries = try db.read { try SetlistItem.filter(Column("setlistID") == list.id!).order(Column("position")).fetchAll($0) }
precondition(retained == renamed && renamedEntries == after.filter { $0.setlistID == list.id! })
print("PASS: rename preserves folder, order, entries and newer titles")
try await store.editSetlists(try db.read { try Setlist.fetchAll($0, keys: ids) }, title: nil, parentID: nil)
let restored = try db.read { try Setlist.fetchAll($0, keys: ids) }
precondition(restored.allSatisfy { $0.parentID == nil })
try await store.deleteSetlists([filed], activeID: nil)
do {
    try await store.editSetlists(restored, title: nil, parentID: folder.id)
    preconditionFailure("A deleted folder was accepted")
} catch CollectionsStore.ItemError.stale {}
print("PASS: insertion, duplication, independent folder creation, batch move, No Folder and stale folder")

try db.write { db in
    try db.execute(sql: """
        CREATE TABLE annotationLayer(id INTEGER PRIMARY KEY, scoreID INTEGER);
        CREATE TABLE annotationMark(id INTEGER PRIMARY KEY, layerID INTEGER, page INTEGER, kind TEXT, content TEXT);
        INSERT INTO annotationLayer VALUES(1, 2);
        INSERT INTO annotationMark VALUES(1, 1, 3, 'text', 'Après la reprise'),
                                         (2, 1, 4, 'stamp', 'Après'),
                                         (3, 1, 5, 'text', 'Coda');
        """)
}
let hits = try await AnnotationMatch.find("APRES", in: db)
precondition(hits.count == 1 && hits[0].scoreID == 2 && hits[0].page == 3 && hits[0].snippet == "Après la reprise")
print("PASS: annotation text, accent folding, stamp exclusion and page mapping")

// A shorter revision keeps the mark on disk. A visible hit in a different
// document must remain searchable while the absent page is dormant.
try db.write { db in
    try db.execute(sql: """
        UPDATE score SET pageCount = 1 WHERE id = 2;
        INSERT INTO annotationLayer VALUES(2, 1);
        INSERT INTO annotationMark VALUES(4, 2, 0, 'text', 'Après interlude');
        """)
}
let shortened = try await AnnotationMatch.find("APRES", in: db)
precondition(shortened.map(\.id) == [4])
try db.write { try $0.execute(sql: "UPDATE score SET pageCount = 4 WHERE id = 2") }
let recovered = try await AnnotationMatch.find("APRES", in: db)
precondition(recovered.map(\.id) == [4, 1] && recovered.last?.page == 3)
try db.write { try $0.execute(sql: "UPDATE score SET pageCount = 5 WHERE id = 2") }
print("PASS: text search omits dormant pages and recovers the original mark after restoration")

let usageDB = try DatabaseQueue()
try usageDB.write { try $0.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES(1)") }
var usageMigrations = DatabaseMigrator()
UsageMigrations.register(in: &usageMigrations)
try usageMigrations.migrate(usageDB)
checkUsageRows()
let usage = UsageStore(dbQueue: usageDB)
let now = Date(timeIntervalSince1970: 1_710_000_000)
let old = try await usage.begin(scoreID: 1, at: now.addingTimeInterval(-400 * 86400))
try await usage.update(sessionID: old!, seconds: 90, pagesTurned: 3)
_ = try await usage.begin(scoreID: 1, at: now)
let totals = try await usage.lifetimeTotals()
precondition(totals.views == 2 && totals.seconds == 90)
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(secondsFromGMT: 0)!
let lastMonth = UsageGoal.Period.month.interval(previous: true, now: now, calendar: calendar)!
let month = UsageGoal.Period.month.interval(previous: false, now: now, calendar: calendar)!
precondition(lastMonth.end == month.start && lastMonth.duration == 29 * 86400)
precondition(UsageGoal.Period.allTime.interval(previous: false) == nil)
print("PASS: leap month boundaries and all-time usage beyond 90 days")

try checkLayers()

let outer = try await store.createSetlist(title: "Concerts", isFolder: true)
let inner = try await store.createSetlist(title: "December", isFolder: true, parentID: outer.id)
let concert = try await store.createSetlist(title: "Evening", parentID: inner.id)
let nested = [concert, outer, inner]
precondition(nested.navigationIDs(to: concert.id!) == [outer.id!, inner.id!, concert.id!])
precondition(nested.navigationIDs(to: inner.id!) == [outer.id!, inner.id!])
precondition(nested.navigationIDs(to: -1).isEmpty)
precondition([concert].navigationIDs(to: concert.id!) == [concert.id!])
var cyclic = outer
cyclic.parentID = inner.id
precondition([concert, inner, cyclic].navigationIDs(to: concert.id!) == [outer.id!, inner.id!, concert.id!])
print("PASS: nested setlist navigation, missing parents, stale IDs and cycles")

func bookmark(_ title: String, _ start: Int, _ end: Int? = nil) -> PageBookmark {
    PageBookmark(id: nil, scoreID: 1, title: title, startPage: start, endPage: end, createdAt: Date())
}
let entries = [bookmark("Movement", 1, 6), bookmark("Solo", 3, 4), bookmark("Coda", 6), bookmark("Ending", 6)]
precondition(entries.label(at: 0) == nil)
precondition(entries.label(at: 1) == "Movement, page 1")
precondition(entries.label(at: 4) == "Solo, page 2")
precondition(entries.label(at: 5) == "Movement, page 5")
precondition(entries.label(at: 6) == "Movement, page 6")
precondition(entries.label(at: 7) == nil)
precondition([bookmark("Page only", 3)].label(at: 3) == nil)
var active = bookmark("A76I", 1, 2)
active.id = 75
let sameStart = [bookmark("Earlier", 1, 2), active, bookmark("A76P", 3)]
precondition(sameStart.label(at: 1) == "Earlier, page 1")
precondition(sameStart.label(at: 2, activeBookmarkID: 75) == "A76I, page 2")
precondition(sameStart.label(at: 3, activeBookmarkID: 75) == nil)
precondition([bookmark("A75I", 3, 3)].label(at: 3) == "A75I")
print("PASS: seek labels describe the active Item, relative pages and overlapping ranges")

try checkPDFMigrations()

try await checkSetlistWrites(in: db)

private func checkSetlistWrites(in db: DatabaseQueue) async throws {
    try await db.write { db in
        try db.execute(sql: "INSERT INTO score(id, deletedAt) VALUES (3, CURRENT_TIMESTAMP)")
        try db.execute(sql: "INSERT INTO score(id, missingFilename) VALUES (4, 'Missing.pdf')")
    }
    let store = CollectionsStore(dbQueue: db)
    let sourceList = try await store.createSetlist(title: "Source", scoreIDs: [1, 2])
    let source = sourceList.id!
    let targetList = try await store.createSetlist(title: "Target", scoreIDs: [2])
    let target = targetList.id!
    let destination = allLibraries(targetList)
    func items(_ listID: Int64) async throws -> [SetlistItem] {
        try await db.read { db in
            try SetlistItem.filter(Column("setlistID") == listID).order(Column("position")).fetchAll(db)
        }
    }
    func expect(_ snapshot: [SetlistItem]) async throws {
        let current = try await items(target)
        precondition(current == snapshot)
    }
    // A chooser creates an empty destination and appends the ordered selection only on a row tap.
    let folder = try await store.createSetlist(title: "Favourites", isFolder: true)
    let created = try await store.createSetlist(title: "My Setlist", parentID: folder.id)
    let empty = try await items(created.id!)
    precondition(empty.isEmpty)
    try await store.append(scoreIDs: [1], to: allLibraries(created))
    try await store.append(scoreIDs: [2, 1], to: allLibraries(created))
    let added = try await items(created.id!)
    precondition(added.map(\.scoreID) == [1, 2, 1] && added.map(\.position) == [0, 1, 2])
    do {
        try await store.append(scoreIDs: [2, 3, 1], to: allLibraries(created))
        preconditionFailure("A stale selection should roll back the whole append")
    } catch CollectionsStore.ItemError.unavailable {}
    do {
        try await store.append(scoreIDs: [1], to: allLibraries(folder))
        preconditionFailure("Folders cannot receive scores")
    } catch CollectionsStore.ItemError.stale {}
    let unchanged = try await items(created.id!)
    precondition(unchanged == added)
    print("PASS: chooser creation, ordered single and batch adds, repeated items, folder rejection and rollback")

    let clipboard = try await items(source)
    let cut = clipboard[0]
    try await store.removeItems([cut], from: allLibraries(sourceList))
    let pause = SetlistItem(setlistID: source, placeholderTitle: "Pause", position: 0)
    try await store.paste([cut, pause, cut], into: destination)
    let before = try await items(target)
    precondition(before.map(\.scoreID) == [2, 1, nil, 1] && before[2].placeholderTitle == "Pause")
    precondition(before.map(\.position) == [0, 1, 2, 3])
    precondition(Set(before.compactMap(\.id)).count == 4 && !before.contains { $0.id == cut.id })
    let addition = SetlistItem(setlistID: target, scoreID: 2, position: 0)
    let cue = SetlistItem(setlistID: target, placeholderTitle: "Cue", position: 0)
    let draft = [before[3], addition, cue, before[1], before[2]]
    try await db.write { db in
        try db.execute(sql: """
            CREATE TRIGGER reject_cue BEFORE INSERT ON setlistItem WHEN NEW.placeholderTitle = 'Cue'
            BEGIN SELECT RAISE(ABORT, 'Injected item failure'); END;
            """)
    }
    for paste in [true, false] {
        do {
            if paste { try await store.paste([addition, cue, cut], into: destination) }
            else { try await store.saveItems(in: destination, replacing: before, with: draft) }
            preconditionFailure("Expected the failed insert to abort all changes")
        } catch let error as DatabaseError {
            precondition(error.message == "Injected item failure")
        }
        try await expect(before)
    }
    try await db.write { try $0.execute(sql: "DROP TRIGGER reject_cue") }

    for scoreID: Int64 in [3, 4, 99] {
        do {
            let stale = SetlistItem(setlistID: source, scoreID: scoreID, position: 0)
            try await store.paste([cut, stale], into: destination)
            preconditionFailure("Accepted a stale clipboard score")
        } catch CollectionsStore.ItemError.unavailable {}
        try await expect(before)
    }
    for bad in [[before[1], before[1]], [clipboard[1]], [SetlistItem(setlistID: target, position: 0)]] {
        do {
            try await store.saveItems(in: destination, replacing: before, with: bad)
            preconditionFailure("Accepted duplicate item ID, foreign item or invalid entry")
        } catch CollectionsStore.ItemError.invalid {}
        try await expect(before)
    }

    try await store.saveItems(in: destination, replacing: before, with: draft)
    let saved = try await items(target)
    precondition(saved.map(\.scoreID) == [1, 2, nil, 1, nil])
    precondition(saved.map(\.position) == [0, 1, 2, 3, 4])
    precondition(saved[2].placeholderTitle == "Cue" && saved[4].placeholderTitle == "Pause")
    precondition([saved[0].id, saved[3].id, saved[4].id] == [before[3].id, before[1].id, before[2].id])

    // Replace a cue in another editor without changing the number of rows.
    // A pending move must not write over that replacement or touch a second list.
    var replacement = saved
    replacement[2] = addition
    try await store.saveItems(in: destination, replacing: saved, with: replacement)
    let replaced = try await items(target)
    var pending = saved
    pending.swapAt(1, 2)
    let tail = Array(replaced.dropFirst())
    for invalid in [pending, Array(replaced.dropLast()), [replaced[1]] + tail, [clipboard[1]] + tail] {
        do {
            try await store.reorderItems(invalid, in: destination)
            preconditionFailure("A stale, incomplete, duplicate or mixed-list order was accepted")
        } catch CollectionsStore.ItemError.stale {}
        try await expect(replaced)
    }

    // A stale member anywhere in a bulk action rolls back the first
    // removal, even when another occurrence points at the same score.
    var retargeted = replaced[1]
    retargeted.scoreID = 1
    var changedCue = replaced[4]
    changedCue.placeholderTitle = "Old cue"
    for stale in [saved[2], clipboard[1], replaced[0], retargeted, changedCue] {
        do {
            try await store.removeItems([replaced[0], stale], from: destination)
            preconditionFailure("Removed a stale, duplicate or foreign occurrence")
        } catch CollectionsStore.ItemError.stale {}
        try await expect(replaced)
    }
    try await store.removeItems([replaced[1]], from: destination)
    let newer = try await items(target)
    do {
        try await store.saveItems(in: destination, replacing: replaced, with: [])
        preconditionFailure("A stale editor overwrote a newer setlist")
    } catch CollectionsStore.ItemError.stale {}
    try await expect(newer)
    // A reorder changes positions without adding or removing any IDs.
    try await store.reorderItems(Array(newer.reversed()), in: destination)
    do {
        try await store.saveItems(in: destination, replacing: newer, with: [addition])
        preconditionFailure("A stale editor overwrote a newer order")
    } catch CollectionsStore.ItemError.stale {}
    let reordered = try await items(target)
    precondition(reordered.map(\.id) == newer.reversed().map(\.id))
    precondition(reordered.map(\.position) == Array(reordered.indices))
    precondition(reordered.first?.placeholderTitle == "Pause")
    // A second window moves a row using the old positions and the same IDs.
    var delayed = newer
    delayed.swapAt(0, 1)
    do {
        try await store.reorderItems(delayed, in: destination)
        preconditionFailure("Stale direct move overwrote a newer order with identical occurrence IDs")
    } catch CollectionsStore.ItemError.stale {}
    try await expect(reordered)
    let other = try await items(source)
    precondition(other == [clipboard[1]])
    try await store.saveItems(in: destination, replacing: reordered, with: [])
    try await expect([])
    try await store.deleteSetlists([targetList], activeID: nil)
    do {
        try await store.saveItems(in: destination, replacing: [], with: [addition])
        preconditionFailure("A deleted setlist was accepted as empty")
    } catch CollectionsStore.ItemError.stale {}
    print("PASS: atomic mixed paste and editor save, duplicate scores, stable IDs, stale items and rollback")
}

try await checkBookmarkSaves()
try await checkSetlistActions(in: db)

private func checkSetlistActions(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    let folder = try await store.createSetlist(title: "Programme", isFolder: true)
    let source = try await store.createSetlist(title: "Étude 2026", parentID: folder.id, scoreIDs: [1, 2, 1])
    try await store.appendPlaceholder("Pause", to: source.id!)
    let other = try await store.createSetlist(title: "Encore", parentID: folder.id)

    func children() async throws -> [Setlist] {
        try await db.read { db in
            try Setlist.filter(Column("parentID") == folder.id).order(Column("position")).fetchAll(db)
        }
    }
    func items(_ list: Setlist) async throws -> [SetlistItem] {
        try await db.read { db in
            try SetlistItem.filter(Column("setlistID") == list.id).order(Column("position")).fetchAll(db)
        }
    }
    let root = try await db.read { try Setlist.filter(Column("parentID") == nil).order(Column("position")).fetchAll($0) }
    let copy = CollectionsStore.SetlistCopy(title: source.title, items: try await items(source))
    try await store.duplicateSetlist(source, from: copy)
    // Temporarily missing originals remain linked to both lists.
    try await db.write { try $0.execute(sql: "UPDATE score SET missingFilename = 'Missing.pdf' WHERE id = 2") }
    try await store.duplicateSetlist(source)
    try await db.write { try $0.execute(sql: "UPDATE score SET missingFilename = NULL WHERE id = 2") }
    let initial = try await children()
    precondition(initial.map(\.title) == ["Étude 2026", "Étude 2026 3", "Étude 2026 2", "Encore"])
    precondition(Set(initial.compactMap(\.id)).count == 4)
    var seen = Set(copy.items.compactMap(\.id))
    for clone in initial[1...2] {
        let entries = try await items(clone)
        precondition(entries.map(\.scoreID) == [1, 2, 1, nil] && entries.last?.placeholderTitle == "Pause")
        precondition(entries.map(\.position) == [0, 1, 2, 3])
        precondition(entries.allSatisfy { seen.insert($0.id!).inserted })
    }

    let ids = initial.compactMap(\.id)
    let bottom = [ids[0], ids[2], ids[3], ids[1]]
    let top = [ids[1], ids[0], ids[2], ids[3]]
    try await store.reorderSetlists(in: folder.id, replacing: ids, with: bottom, siblings: initial, activeID: nil)
    let atBottom = try await children()
    precondition(atBottom.compactMap(\.id) == bottom)
    do {
        try await store.reorderSetlists(in: folder.id, replacing: ids, with: top, siblings: initial, activeID: nil)
        preconditionFailure("Stale order overwrote a newer move")
    } catch CollectionsStore.ItemError.stale {}
    for bad in [[ids[0], ids[0], ids[1], ids[2]], [folder.id!, ids[0], ids[1], ids[2]], Array(ids.dropLast())] {
        do {
            try await store.reorderSetlists(in: folder.id, replacing: bottom, with: bad, siblings: atBottom, activeID: nil)
            preconditionFailure("Accepted duplicate, foreign or missing IDs")
        } catch CollectionsStore.ItemError.invalid {}
    }
    try await store.reorderSetlists(in: folder.id, replacing: bottom, with: top, siblings: atBottom, activeID: nil)
    let atTop = try await children()
    precondition(atTop.compactMap(\.id) == top)
    let rootAfter = try await db.read { try Setlist.filter(Column("parentID") == nil).order(Column("position")).fetchAll($0) }
    precondition(rootAfter == root)

    // A reusable clipboard survives changes to the source. Destination position is resolved at paste time.
    try await store.removeItems([copy.items[1]], from: allLibraries(source))
    try await store.duplicateSetlist(other, from: copy)
    let pasted = try await children()
    precondition(pasted.last?.title == "Étude 2026 4")
    let retained = try await items(pasted.last!)
    precondition(retained.map(\.scoreID) == [1, 2, 1, nil] && retained.last?.placeholderTitle == "Pause")
    let shorter = try await items(source)
    precondition(shorter.map(\.scoreID) == [1, 1, nil])

    let broken = CollectionsStore.SetlistCopy(title: copy.title, items: copy.items + [
        SetlistItem(setlistID: source.id!, scoreID: 999, position: 4)
    ])
    do {
        try await store.duplicateSetlist(source, from: broken)
        preconditionFailure("Paste accepted a permanently missing score")
    } catch CollectionsStore.ItemError.unavailable {}
    let deletedFolder = try await store.deleteSingle(folder, activeID: nil)
    let afterFailure = try await children()
    precondition(!deletedFolder && afterFailure == pasted)
    let deleted = try await store.deleteSingle(source, activeID: nil)
    let untouched = try await items(pasted.last!)
    precondition(deleted && untouched == retained)
    do {
        try await store.duplicateSetlist(source)
        preconditionFailure("Duplicated a deleted source")
    } catch CollectionsStore.ItemError.stale {}
    let empty = try await store.createSetlist(title: "Empty", isFolder: true)
    let deletedEmpty = try await store.deleteSingle(empty, activeID: nil)
    precondition(deletedEmpty)
    print("PASS: numbered setlist copies, reusable snapshot paste, sibling ordering, stale moves, rollback and swipe delete")
}

try await checkSetlistImport(in: db)

private func checkSetlistImport(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    let title = "Étude & Repeat"
    try await store.createSetlist(title: title, isFolder: true)
    let entries: [(scoreID: Int64?, placeholderTitle: String?)] = [(1, nil), (nil, "Cue & Pause"), (1, nil)]
    do {
        _ = try await store.importSetlistIfAbsent(title: title, entries: entries + [(999, nil)])
        preconditionFailure("Imported a stale score")
    } catch CollectionsStore.ItemError.unavailable {}
    let retried = try await store.importSetlistIfAbsent(title: title, entries: entries)
    precondition(retried)
    let duplicate = try await store.importSetlistIfAbsent(title: "E\u{301}tude & Repeat", entries: [])
    precondition(!duplicate)
    let rows = try await db.read { db in
        try SetlistItem.fetchAll(db, sql: """
            SELECT i.* FROM setlistItem i JOIN setlist s ON i.setlistID = s.id
            WHERE s.title = ? ORDER BY i.position
            """, arguments: [title])
    }
    precondition(rows.map(\.scoreID) == [1, nil, 1] && rows[1].placeholderTitle == "Cue & Pause")
    precondition(Set(rows.compactMap(\.id)).count == 3)
    async let one = store.importSetlistIfAbsent(title: "Empty import", entries: [])
    async let two = store.importSetlistIfAbsent(title: "Empty import", entries: [])
    let winners = try await [one, two]
    precondition(winners.filter { $0 }.count == 1)
    print("PASS: atomic backup setlists, retry, repeated rows, placeholders and concurrent duplicate imports")
}

try await checkReaderStorage()

try await checkFilteredSetlistOrder(in: db)

private func checkFilteredSetlistOrder(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    let folder = try await store.createSetlist(title: "Concert", isFolder: true)
    for name in ["First", "Hidden", "Second", "Third", "Other"] {
        try await store.createSetlist(title: name, parentID: folder.id, scoreIDs: [1, 2, 1])
    }
    func siblings(_ parent: Int64?) async throws -> [Setlist] {
        try await db.read { db in
            try Setlist.filter(Column("parentID") == parent).order(Column("position"), Column("id")).fetchAll(db)
        }
    }
    let root = try await siblings(nil)
    try await db.write { db in
        try db.execute(sql: """
            UPDATE setlist SET position = 5 * position WHERE parentID = ?;
            INSERT INTO activeLibrary VALUES (1, 10);
            INSERT INTO library_setlist SELECT 10, id FROM setlist
                WHERE parentID = ? AND title IN ('First','Second','Third');
            INSERT INTO library_setlist SELECT 20, id FROM setlist WHERE parentID = ? AND title = 'Hidden';
            """, arguments: [folder.id, folder.id, folder.id])
    }
    let original = try await siblings(folder.id)
    let ids = original.compactMap(\.id)
    let visible = [ids[0], ids[2], ids[3]]
    let top = [ids[3], ids[0], ids[2]]
    func move(_ before: [Int64], _ after: [Int64], among rows: [Setlist]) async throws {
        try await store.reorderSetlists(in: folder.id, replacing: before, with: after, siblings: rows, activeID: 10)
    }
    try await move(visible, top, among: original)
    let moved = try await siblings(folder.id)
    precondition(moved.compactMap(\.id) == [ids[3], ids[1], ids[0], ids[2], ids[4]])
    precondition(moved[1] == original[1] && moved[4] == original[4])
    precondition(moved.map(\.position) == original.map(\.position))
    do {
        try await move(visible, top, among: original)
        preconditionFailure("Replaced a newer sibling order")
    } catch CollectionsStore.ItemError.stale {}
    try await move(top, visible, among: moved)
    for stale in [[ids[0], ids[1]], [ids[2], ids[0]], [ids[0], folder.id!], [ids[0], ids[2]]] {
        do {
            try await move(stale, Array(stale.reversed()), among: original)
            preconditionFailure("Reordered hidden, stale, foreign or omitted rows")
        } catch CollectionsStore.ItemError.stale {}
    }
    try await db.write { try $0.execute(sql: "UPDATE activeLibrary SET libraryID = 20") }
    do {
        try await move(visible, top, among: original)
        preconditionFailure("Accepted switched library")
    } catch CollectionsStore.ItemError.stale {}
    try await db.write { db in
        try db.execute(sql: """
            UPDATE activeLibrary SET libraryID = 10;
            DELETE FROM library_setlist WHERE itemID = ?;
            """, arguments: [ids[2]])
    }
    do {
        try await move(visible, top, among: original)
        preconditionFailure("Accepted changed membership")
    } catch CollectionsStore.ItemError.stale {}
    let childrenAfter = try await siblings(folder.id)
    let rootAfter = try await siblings(nil)
    precondition(childrenAfter == original && rootAfter == root)
    try await db.write { try $0.execute(sql: "DELETE FROM activeLibrary") }
    print("PASS: filtered sibling moves preserve hidden slots, parent, sparse order and stale guards")
}

try await checkBookmarkWrites(in: db)

private func checkBookmarkWrites(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    func document(_ id: Int64) -> AnnotationDocument {
        AnnotationDocument(scoreID: id, sha256: "current", addedAt: Date(timeIntervalSince1970: 0))
    }
    func bookmarks() async throws -> [PageBookmark] {
        try await db.read { try PageBookmark.filter(Column("scoreID") == 2).order(Column("id")).fetchAll($0) }
    }
    for (start, end) in [(-1, nil), (5, nil), (3, 2), (0, 5)] as [(Int, Int?)] {
        do {
            try await store.saveBookmark(nil, for: document(2), title: "Outside", startPage: start, endPage: end)
            preconditionFailure("Accepted invalid pages")
        } catch CollectionsStore.BookmarkError.invalidRange {}
    }
    try await store.saveBookmark(nil, for: document(2), title: "Page", startPage: 4, endPage: nil)
    try await store.saveBookmark(nil, for: document(2), title: "Item", startPage: 0, endPage: 1)
    let original = try await bookmarks()
    precondition(original.count == 2)
    // Mirror the virtual rows without running the full score migration.
    try await db.write { db in
        try db.execute(sql: "INSERT INTO score(id, bookmarkID, pageCount) VALUES (5, ?, 1), (6, ?, 2)",
                       arguments: [original[0].id, original[1].id])
    }
    // The physical row resolves, then ReaderStorage rejects its empty document.
    try await db.write { try $0.execute(sql: "INSERT INTO score(id, pageCount) VALUES (7, 0)") }
    do {
        try await store.saveBookmark(nil, for: document(7), title: "Empty", startPage: 0, endPage: nil)
        preconditionFailure("Accepted a page in an empty PDF")
    } catch ReaderStorage.Conflict.score {}
    try await db.write { try $0.execute(sql: "DELETE FROM score WHERE id = 7") }
    for parent: Int64 in [3, 4, 5, 6] {
        do {
            try await store.saveBookmark(nil, for: document(parent), title: "Invalid parent", startPage: 0, endPage: nil)
            preconditionFailure("Accepted trashed, missing or virtual parent")
        } catch CollectionsStore.BookmarkError.stale {}
    }
    let list = try await store.createSetlist(title: "Bookmarks", scoreIDs: [2, 5, 6, 6])
    func members() async throws -> [Int64] {
        try await db.read { db in
            try Int64.fetchAll(db, sql: "SELECT scoreID FROM setlistItem WHERE setlistID = ? ORDER BY position",
                               arguments: [list.id])
        }
    }
    do {
        try await store.saveBookmark(original[1], for: document(1), title: "Wrong parent", startPage: 1, endPage: nil)
        preconditionFailure("Moved a bookmark to a different document with the same digest and date")
    } catch CollectionsStore.BookmarkError.stale {}
    try await store.saveBookmark(original[1], for: document(2), title: "Edited", startPage: 3, endPage: 4)
    do {
        try await store.saveBookmark(original[1], for: document(2), title: "Late", startPage: 2, endPage: nil)
        preconditionFailure("Overwrote a newer edit")
    } catch CollectionsStore.BookmarkError.stale {}
    do {
        try await store.deleteBookmarks(original, for: document(2), activeID: nil)
        preconditionFailure("Deleted a newer edit")
    } catch CollectionsStore.BookmarkError.stale {}
    let updated = try await bookmarks()
    precondition(updated.count == 2 && updated[1].title == "Edited" && updated[1].endPage == 4)
    func rejectDeletion(_ rows: [PageBookmark], parent: Int64 = 2) async throws {
        do {
            try await store.deleteBookmarks(rows, for: document(parent), activeID: nil)
            preconditionFailure("Accepted a stale bookmark deletion")
        } catch CollectionsStore.BookmarkError.stale {}
        let remaining = try await bookmarks()
        let occurrences = try await members()
        precondition(remaining == updated && occurrences == [2, 5, 6, 6])
    }
    try await rejectDeletion([updated[0], updated[0]])
    try await rejectDeletion(updated, parent: 1)
    try await db.write { try $0.execute(sql: "UPDATE score SET sha256 = 'replacement' WHERE id = 2") }
    try await rejectDeletion(updated)
    try await db.write { try $0.execute(sql: "UPDATE score SET sha256 = 'current', addedAt = '2026-01-01' WHERE id = 2") }
    try await rejectDeletion(updated)
    try await db.write { try $0.execute(sql: "UPDATE score SET addedAt = '1970-01-01' WHERE id = 2") }
    try await db.write { try $0.execute(sql: "UPDATE score SET pageCount = 0 WHERE id = 6") }
    do {
        try await store.append(scoreIDs: [5, 6], to: allLibraries(list))
        preconditionFailure("Appended a bookmark outside the current document")
    } catch CollectionsStore.ItemError.unavailable {}
    let preserved = try await members()
    precondition(preserved == [2, 5, 6, 6])
    let rows = try await db.read { db in
        try SetlistItem.filter(Column("setlistID") == list.id).order(Column("position")).fetchAll(db)
    }
    do {
        try await store.paste(rows, into: allLibraries(list))
        preconditionFailure("Pasted a dormant bookmark")
    } catch CollectionsStore.ItemError.unavailable {}
    try await store.saveItems(in: allLibraries(list), replacing: rows, with: rows)
    try await store.duplicateSetlist(list)
    let copied = try await db.read { db in
        let copy = try Setlist.filter(Column("title") == "Bookmarks 2").fetchOne(db)!
        return try SetlistItem.filter(Column("setlistID") == copy.id).order(Column("position")).fetchAll(db)
    }
    precondition(copied.map(\.scoreID) == rows.map(\.scoreID))
    precondition(Set(copied.compactMap(\.id)).isDisjoint(with: rows.compactMap(\.id)))
    // Neither the virtual row nor its parent currently has a readable page.
    try await db.write { try $0.execute(sql: "UPDATE score SET pageCount = 0 WHERE id = 2") }
    try await store.deleteBookmarks([updated[1]], for: document(2), activeID: nil)
    try await db.write { try $0.execute(sql: "UPDATE score SET pageCount = 5 WHERE id = 2") }
    let surviving = try await members()
    precondition(surviving == [2, 5])
    print("PASS: bookmark parents, range, stale save and delete, scoped setlist cascades")
}

// The preceding fixtures include deleted, missing and virtual scores (3, 4 and 5).
try db.write { db in
    try db.execute(sql: """
        CREATE TABLE scoreNote(scoreID INTEGER, sha256 TEXT, page INTEGER, text TEXT, remind INTEGER,
                               PRIMARY KEY(scoreID, sha256, page));
        INSERT INTO scoreNote VALUES
            (2, 'current', 3, 'Après' || char(10) || 'the repeat', 0),
            (2, 'current', 1, 'Après movement', 1),
            (2, 'old', 1, 'Après stale', 0),
            (2, 'current', -1, 'Après invalid', 0),
            (2, 'current', 5, 'Après dormant', 0),
            (3, 'current', 0, 'Après deleted', 0),
            (4, 'current', 0, 'Après missing', 0),
            (5, 'current', 0, 'Après virtual', 0);
        """)
}
let marksOnly = try await AnnotationMatch.find("APRES", in: db)
precondition(marksOnly.map(\.identifier) == ["annotation-4", "annotation-1"])
let withNotes = try await AnnotationMatch.find("APRES", in: db, includeNotes: true)
precondition(withNotes.map(\.identifier) == ["annotation-4", "note-2-1", "annotation-1", "note-2-3"])
precondition(withNotes[1].noteRevision == "current" && withNotes[2].noteRevision == nil)
precondition(withNotes[3].snippet == "Après the repeat")
let noteOnly = try await AnnotationMatch.find("REPEAT", in: db, includeNotes: true)
precondition(noteOnly.count == 1 && noteOnly[0].scoreID == 2 && noteOnly[0].page == 3)
print("PASS: physical page note search, current digest, inactive reminders, distinct text mark hits")

try await checkCopyTargets(in: db)

private func checkCopyTargets(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    let list = try await store.createSetlist(title: "Copy Target", scoreIDs: [1, 1])
    let snapshot = CollectionsStore.SetlistCopy(title: "Snapshot", items: [])
    func reject(_ target: Setlist, from copy: CollectionsStore.SetlistCopy? = nil, activeID: Int64? = nil) async throws {
        do {
            try await store.duplicateSetlist(target, from: copy, activeID: activeID)
            preconditionFailure("Accepted stale setlist copy target")
        } catch CollectionsStore.ItemError.stale {}
    }
    var reused = list
    reused.createdAt = list.createdAt.addingTimeInterval(-60)
    try await reject(reused)
    do {
        try await store.renameSetlist(reused, to: "Stale Rename")
        preconditionFailure("A stale swipe renamed a replacement with the same ID and title")
    } catch CollectionsStore.ItemError.stale {}
    let untouched = try await db.read { try Setlist.fetchOne($0, key: list.id!)! }
    precondition(untouched.title == list.title)
    try await store.renameSetlist(list, to: "Renamed Target")
    try await reject(list, from: snapshot)
    let renamed = try await db.read { try Setlist.fetchOne($0, key: list.id!)! }
    try await db.write { db in
        try db.execute(sql: """
            INSERT INTO activeLibrary VALUES (1, 20);
            INSERT INTO library_setlist VALUES (10, ?);
            """, arguments: [list.id])
    }
    try await reject(renamed, activeID: 10)
    try await reject(renamed, from: snapshot, activeID: 20)
    let newer = try await db.read { try Setlist.filter(Column("id") > list.id!).fetchCount($0) }
    precondition(newer == 0)
    try await db.write { try $0.execute(sql: "UPDATE activeLibrary SET libraryID = 10") }
    try await store.duplicateSetlist(renamed, activeID: 10)
    try await db.write { try $0.execute(sql: "DELETE FROM activeLibrary") }
    print("PASS: duplicate and paste reject reused, renamed, hidden and switched setlist targets")
}

try await checkRowPaste(in: db)

private func checkRowPaste(in db: DatabaseQueue) async throws {
    let store = CollectionsStore(dbQueue: db)
    let list = try await store.createSetlist(title: "Row target", scoreIDs: [1])
    let id = list.id!
    let copied = [SetlistItem(setlistID: id, placeholderTitle: "Pause", position: 0)]
    // Model the active-plus-owner placeholder trigger omitted by this harness.
    try await db.write { db in
        try db.execute(sql: """
            CREATE TABLE library_placeholder(libraryID INTEGER, itemID INTEGER, PRIMARY KEY(libraryID, itemID));
            CREATE TRIGGER library_placeholder_add AFTER INSERT ON setlistItem WHEN NEW.placeholderTitle IS NOT NULL
            BEGIN
                INSERT INTO library_placeholder SELECT libraryID, NEW.id FROM activeLibrary
                UNION SELECT libraryID, NEW.id FROM library_setlist WHERE itemID = NEW.setlistID;
            END;
            INSERT INTO library_setlist VALUES (10, ?);
            INSERT INTO activeLibrary VALUES (1, 10);
            """, arguments: [id])
    }
    func check(_ owners: [Int64]) async throws {
        let rows = try await db.read { db in
            try SetlistItem.filter(Column("setlistID") == id).order(Column("position")).fetchAll(db)
        }
        let actual = try await db.read { try Int64.fetchAll($0, sql: "SELECT libraryID FROM library_placeholder ORDER BY itemID, libraryID") }
        precondition(rows.count == owners.count + 1 && rows.first?.scoreID == 1)
        precondition(rows.dropFirst().allSatisfy { $0.placeholderTitle == "Pause" } && actual == owners)
    }
    func reject(_ target: Setlist, activeID: Int64?) async throws {
        let destination = SetlistDestination(list: target, activeID: activeID, ownerID: 10)
        do {
            try await store.paste(copied, into: destination)
            preconditionFailure("Accepted stale row paste")
        } catch CollectionsStore.ItemError.stale {}
        do {
            try await store.append(scoreIDs: [1], to: destination)
            preconditionFailure("Accepted stale Add")
        } catch CollectionsStore.ItemError.stale {}
        let baseline = try await db.read { try SetlistItem.filter(Column("setlistID") == id).fetchAll($0) }
        do {
            try await store.removeItems(baseline, from: destination)
            preconditionFailure("Removed from a stale setlist destination")
        } catch CollectionsStore.ItemError.stale {}
        do {
            try await store.reorderItems(baseline, in: destination)
            preconditionFailure("Reordered a stale setlist destination")
        } catch CollectionsStore.ItemError.stale {}
        let cue = SetlistItem(setlistID: id, placeholderTitle: "New", position: 0)
        do {
            try await store.saveItems(in: destination, replacing: baseline, with: [cue])
            preconditionFailure("Accepted stale editor save")
        } catch CollectionsStore.ItemError.stale {}
        try await check([])
    }
    // Change libraries between capturing the destination and executing the queued write.
    try await db.write { try $0.execute(sql: "UPDATE activeLibrary SET libraryID = 20") }
    try await reject(list, activeID: 10)
    try await reject(list, activeID: nil)
    try await reject(list, activeID: 20)
    try await db.write { db in
        try db.execute(sql: "UPDATE activeLibrary SET libraryID = 10")
        try db.execute(sql: "UPDATE library_setlist SET libraryID = 20 WHERE itemID = ?", arguments: [id])
    }
    try await reject(list, activeID: 10)
    try await db.write { try $0.execute(sql: "DELETE FROM activeLibrary") }
    try await reject(list, activeID: nil)
    try await db.write { try $0.execute(sql: "UPDATE library_setlist SET libraryID = 10 WHERE itemID = ?", arguments: [id]) }
    var reused = list
    reused.createdAt = list.createdAt.addingTimeInterval(-60)
    try await reject(reused, activeID: nil)
    try await store.paste(copied, into: .init(list: list, activeID: nil, ownerID: 10))
    try await check([10])
    try await db.write { try $0.execute(sql: "INSERT INTO activeLibrary VALUES (1, 10)") }
    try await store.paste(copied, into: .init(list: list, activeID: 10, ownerID: 10))
    try await check([10, 10])
    try await db.write { try $0.execute(sql: "DELETE FROM activeLibrary") }
    print("PASS: Paste, Add and editor check captured scope, owner and identity before writes")
}
