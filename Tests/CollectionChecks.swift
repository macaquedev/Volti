import Foundation
import GRDB

let db = try DatabaseQueue()
try db.write {
  try $0.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES(1),(2)")
}
var migrator = DatabaseMigrator()
CollectionsMigrations.register(in: &migrator)
try migrator.migrate(db)
let store = CollectionsStore(dbQueue: db)
let list = try await store.createSetlist(title: "Temporary")
let other = try await store.createSetlist(title: "Other")
try await store.append(scoreIDs: [1, 2, 1], to: list.id!)
try await store.append(scoreIDs: [1], to: other.id!)
try await store.appendPlaceholder("Break", to: list.id!)
let before = try db.read { try SetlistItem.order(Column("id")).fetchAll($0) }
try await store.removeItems(ids: [before[2].id!])
let after = try db.read { try SetlistItem.order(Column("id")).fetchAll($0) }
let scores = try db.read { try Int.fetchAll($0, sql: "SELECT id FROM score ORDER BY id") }
precondition(after == [before[0], before[1], before[3], before[4]] && scores == [1, 2])
print("PASS: duplicate, other list, placeholder, score and order all retained")
let top = try await store.createSetlist(title: "Top", atTop: true)
precondition(top.position < list.position)
try await store.duplicateSetlist(list)
let sorted = try db.read { try Setlist.order(Column("position")).fetchAll($0) }
precondition(sorted.map(\.title) == ["Top", "Temporary", "Temporary copy", "Other"])
let ids = [list.id!, other.id!]
try await store.editSetlists(ids, title: "ignored", parentID: nil, newFolder: "Archive")
let grouped = try db.read { try Setlist.fetchAll($0, keys: ids) }
precondition(
  grouped[0].parentID != nil && grouped[0].parentID == grouped[1].parentID
    && !grouped.contains { $0.title == "ignored" })
try await store.editSetlists(ids, title: nil, parentID: nil, newFolder: nil)
let restored = try db.read { try Setlist.fetchAll($0, keys: ids) }
precondition(restored.allSatisfy { $0.parentID == nil })
print("PASS: insertion, duplication, batch folder creation, move and No Folder")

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

let usageDB = try DatabaseQueue()
try usageDB.write { try $0.execute(sql: "CREATE TABLE score(id INTEGER PRIMARY KEY); INSERT INTO score VALUES(1)") }
var usageMigrations = DatabaseMigrator()
UsageMigrations.register(in: &usageMigrations)
try usageMigrations.migrate(usageDB)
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
precondition(entries.label(at: 1) == "Movement")
precondition(entries.label(at: 4) == "Solo")
precondition(entries.label(at: 5) == "Movement")
precondition(entries.label(at: 6) == "Coda · Ending")
precondition(entries.label(at: 7) == nil)
print("PASS: seek labels include range ends, overlapping sections and matching starts")

try checkPDFMigrations()
