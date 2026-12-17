import Foundation
import GRDB

func checkScoreLibraries() async throws {
    try await checkPitchSettings()
    try await checkBookmarkCopies()
    try await checkExplicitLibraryRemoval()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let docs = root.appendingPathComponent("Documents")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let backups = BackupStore(directory: root.appendingPathComponent("Backups"))
    let queue = try DatabaseQueue(path: root.appendingPathComponent("live.sqlite").path)
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let migration = AppDatabase.migrator
    try migration.migrate(queue, upTo: "score-audio-tracks")
    let legacy = try await backups.create(named: "Before libraries", from: queue)
    try migration.migrate(queue)
    func snapshot() throws -> LibrarySnapshot { try queue.read { try LibrarySnapshot.load($0) } }
    func add(_ name: String) async throws -> Score {
        try fixturePDF(name, pages: 1).write(to: docs.appendingPathComponent(name))
        return try await store.registerImported(filenames: [name]).first!
    }
    let a = try await add("A.pdf")
    let one = try await store.createLibrary(title: "  All Libraries ")
    let two = try await store.createLibrary(title: "Second")
    var state = try snapshot()
    precondition(one.title == "All Libraries" && state.libraries == [one, two] && state.activeID == nil)
    try await store.selectLibrary(one)
    let b = try await add("B.pdf")
    let collections = CollectionsStore(dbQueue: queue)
    let list = try await collections.createSetlist(title: "Recital", scoreIDs: [a.id!, b.id!, a.id!])
    try await collections.appendPlaceholder("Pause", to: list.id!)
    state = try snapshot()
    precondition(state.scores == [one.id: [b.id!]] && state.setlists == [one.id: [list.id!]])
    precondition(state.placeholderCounts == [one.id: 1])
    let change = SetlistLibraryChange(original: state, libraryID: two.id)
    try await collections.editSetlists([list], title: nil, parentID: nil, libraryChange: change)
    let saved = try snapshot()
    precondition(saved.scores[two.id] == [a.id!, b.id!] && saved.scores[one.id] == [b.id!])
    precondition(saved.setlists == [two.id: [list.id!]] && saved.libraryID(forSetlist: list.id) == two.id)
    precondition(saved.placeholderCounts == [one.id: 1, two.id: 1])
    let backup = try await backups.create(named: "Both", from: queue)
    try await checkLibraryEdits(store, one, two, a, b, list)
    try await store.reorderLibraries([two, one])
    try await rejectedLibraryEdit { try await store.reorderLibraries([one, two]) }
    state = try snapshot()
    let reordered = state.libraries
    precondition(reordered.map(\.id) == [two.id, one.id] && state.activeID == one.id)
    try await rejectedLibraryEdit { try await store.reorderLibraries([reordered[0], reordered[0]]) }
    try await store.renameLibrary(reordered[1], to: "Renamed")
    try await rejectedLibraryEdit { try await store.deleteLibraries(reordered) }
    state = try snapshot()
    precondition(state.libraries.first == reordered.first)
    let renamed = state.libraries[1]
    precondition(renamed.title == "Renamed")
    try await store.deleteLibrary(renamed)
    state = try snapshot()
    precondition(state.activeID == nil && state.scores[one.id] == nil && state.setlists[one.id] == nil)
    try await queue.read { db in
        let counts = try [Score.fetchCount(db), Setlist.fetchCount(db), SetlistItem.fetchCount(db)]
        precondition(counts == [2, 1, 4])
    }
    let c = try await add("C.pdf")
    state = try snapshot()
    precondition(state.scores[two.id] == nil)
    try await backups.restore(backups.list().first { $0.url == legacy }!, into: store)
    state = try snapshot()
    precondition(state == LibrarySnapshot())
    try await backups.restore(backups.list().first { $0.url == backup }!, into: store)
    state = try snapshot()
    let newID = try await queue.read { db in try Score.available.filter(Column("filename") == c.filename).fetchOne(db)!.id! }
    precondition(state.activeID == one.id && state.scores[one.id] == [b.id!, newID])
    precondition(state.placeholderCounts == saved.placeholderCounts)
    precondition(state.setlists == saved.setlists && state.scores[two.id] == saved.scores[two.id])
    try await store.selectLibrary(nil)
    try await queue.write { db in
        try db.execute(sql: "DELETE FROM score; DELETE FROM setlist")
        let empty = try LibrarySnapshot.load(db)
        precondition(empty.activeID == nil && empty.scores.isEmpty && empty.setlists.isEmpty && empty.libraries == [one, two])
    }
    try await checkSetlistLibraries(store, one, two)
    try await checkSetlistDeletion(store, one, two)
    try await checkPlaceholderCounts(store, one, two)
    print("PASS: score libraries, simultaneous memberships, active imports, stale edits, ordering, cascades and backup upgrade")
}

private func rejectedLibraryEdit(_ edit: () async throws -> Void) async throws {
    do { try await edit(); preconditionFailure("Accepted stale library edit") } catch {}
}

private func checkLibraryEdits(_ store: ScoreStore, _ one: ScoreLibrary, _ two: ScoreLibrary,
                               _ a: Score, _ b: Score, _ list: Setlist) async throws {
    let queue = store.dbQueue
    var stale = list
    stale.createdAt = .distantPast
    let oldList = stale
    try await rejectedLibraryEdit {
        try await CollectionsStore(dbQueue: queue).editSetlists([oldList], title: "Stale", parentID: nil, libraryChange: nil)
    }
    var other = b
    other.addedAt = .distantPast
    let staleScore = other
    try await rejectedLibraryEdit { try await store.setMembership(in: one, scores: [staleScore], included: false) }
    let snapshot = try await queue.read { try LibrarySnapshot.load($0) }
    let clear = SetlistLibraryChange(original: snapshot, libraryID: nil)
    try await CollectionsStore(dbQueue: queue).editSetlists([list], title: nil, parentID: nil, libraryChange: clear)
    let cleared = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(cleared.setlists.isEmpty && cleared.scores == snapshot.scores)
    let edits = LibraryEdits(original: [a.id!: [two.id], b.id!: [one.id, two.id]],
                             desired: [a.id!: [one.id, two.id], b.id!: []], openingMembers: cleared.scores)
    try await queue.write { db in
        try edits.apply(in: db, scores: [a, b])
        try db.execute(sql: "UPDATE score SET rating = 3")
        let state = try LibrarySnapshot.load(db)
        precondition(state.scores == [one.id: [a.id!], two.id: [a.id!]] && state.setlists.isEmpty)
    }
    try await store.setMembership(in: two, scores: [a], included: false)
    try await rejectedLibraryEdit {
        try await queue.write { db in
            try db.execute(sql: "UPDATE score SET rating = 4")
            try edits.apply(in: db, scores: [a, b])
        }
    }
    try await queue.read { db in
        let rating = try Score.fetchOne(db, key: a.id!)!.rating
        precondition(rating == 3)
    }
}

private func checkSetlistLibraries(_ store: ScoreStore, _ one: ScoreLibrary, _ two: ScoreLibrary) async throws {
    let db = store.dbQueue
    let collections = CollectionsStore(dbQueue: db)
    try await store.rescan()
    let score = try await db.read { try Score.available.fetchOne($0)! }
    let folder = try await collections.createSetlist(title: "Concert", isFolder: true)
    let other = try await collections.createSetlist(title: "Encore", parentID: folder.id)
    let list = try await collections.createSetlist(title: "Music", scoreIDs: [score.id!])
    let initial = try await db.read { try LibrarySnapshot.load($0) }
    let select = SetlistLibraryChange(original: initial, libraryID: one.id)
    try await collections.editSetlists([list, other], title: nil, parentID: nil, libraryChange: select)
    let assigned = try await db.read { try LibrarySnapshot.load($0) }
    precondition(assigned.setlists[one.id] == [list.id!, other.id!] && assigned.scores[one.id] == [score.id!])
    let retained = try await db.read { try Setlist.fetchOne($0, key: other.id!) }
    precondition(retained?.parentID == folder.id && retained?.position == other.position)
    try await rejectedLibraryEdit {
        try await db.write { db in
            try db.execute(sql: "INSERT INTO library_setlist VALUES (?, ?)", arguments: [two.id, list.id!])
        }
    }
    try await rejectedLibraryEdit {
        let stale = SetlistLibraryChange(original: initial, libraryID: two.id)
        try await collections.editSetlists([list], title: "Lost", parentID: folder.id, libraryChange: stale)
    }
    let live = try await db.read { try Setlist.fetchOne($0, key: list.id!) }
    precondition(live?.title == list.title && live?.parentID == nil)
    try await store.setMembership(in: one, scores: [score], included: false)
    let same = SetlistLibraryChange(original: assigned, libraryID: one.id)
    try await collections.editSetlists([list], title: nil, parentID: nil, libraryChange: same)
    let unchanged = try await db.read { try LibrarySnapshot.load($0) }
    precondition(unchanged.scores[one.id] == nil)
    let move = SetlistLibraryChange(original: assigned, libraryID: two.id)
    try await db.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER rejectScoreLink BEFORE INSERT ON library_score
            BEGIN SELECT RAISE(ABORT, 'Score assignment failed'); END
            """)
    }
    try await rejectedLibraryEdit {
        try await collections.editSetlists([list], title: "New", parentID: folder.id, libraryChange: move)
    }
    try await db.write { db in
        try db.execute(sql: "DROP TRIGGER rejectScoreLink")
        let after = try LibrarySnapshot.load(db)
        precondition(after == unchanged)
    }
    try await collections.editSetlists([list], title: "New", parentID: folder.id, libraryChange: move)
    try await rejectedLibraryEdit {
        try await collections.editSetlists([list], title: "Old", parentID: nil, libraryChange: nil)
    }
    try await db.read { db in
        let saved = try Setlist.fetchOne(db, key: list.id!)!
        let state = try LibrarySnapshot.load(db)
        precondition(saved.title == "New" && saved.parentID == folder.id)
        precondition(state.scores[two.id] == [score.id!] && state.scores[one.id] == nil)
        precondition(state.setlists == [one.id: [other.id!], two.id: [list.id!]])
    }
    print("PASS: exclusive setlist library, additive member scores, atomic folder, title and stale membership checks")
}

private func checkSetlistDeletion(_ store: ScoreStore, _ one: ScoreLibrary, _ two: ScoreLibrary) async throws {
    let db = store.dbQueue
    let collections = CollectionsStore(dbQueue: db)
    let scoreID = try await db.read { try Score.available.fetchOne($0)!.id! }
    try await store.selectLibrary(one)
    let folder = try await collections.createSetlist(title: "Concerts", isFolder: true)
    let nested = try await collections.createSetlist(title: "Winter", isFolder: true, parentID: folder.id)
    let other = try await collections.createSetlist(title: "Programme")
    let immediate = try await collections.deleteSingle(folder, activeID: one.id)
    precondition(!immediate)
    // Membership can change after a swipe or while a confirmation is up.
    try await store.selectLibrary(two)
    do {
        try await collections.deleteSetlists([folder], activeID: one.id)
        preconditionFailure("Accepted a confirmation from another library")
    } catch CollectionsStore.ItemError.stale {}
    let child = try await collections.createSetlist(title: "Hidden", parentID: nested.id, scoreIDs: [scoreID])
    try await collections.appendPlaceholder("Pause", to: child.id!)
    let target = try await db.read { try LibrarySnapshot.load($0).destination(for: child) }
    try await collections.append(scoreIDs: [scoreID], to: target)
    try await store.selectLibrary(one)
    do {
        _ = try await collections.deleteSingle(child, activeID: one.id)
        preconditionFailure("An unowned row was deleted by swipe")
    } catch CollectionsStore.ItemError.outsideLibrary {}
    do {
        try await collections.deleteSetlists([other, folder], activeID: one.id)
        preconditionFailure("Deleted a folder with a hidden grandchild")
    } catch CollectionsStore.ItemError.outsideLibrary {}
    try await db.read { db in
        let contents = try SetlistItem.filter(Column("setlistID") == child.id).order(Column("position")).fetchAll(db)
        let selected = try Setlist.fetchAll(db, keys: [folder.id!, nested.id!, other.id!, child.id!])
        precondition(selected.count == 4 && contents.map(\.scoreID) == [scoreID, nil, scoreID])
    }
    var stale = other
    stale.createdAt = .distantPast
    do {
        try await collections.deleteSetlists([stale], activeID: one.id)
        preconditionFailure("A reused ID was sufficient to authorize deletion")
    } catch CollectionsStore.ItemError.stale {}
    let deleted = try await collections.deleteSingle(other, activeID: one.id)
    precondition(deleted)
    try await store.selectLibrary(nil)
    do {
        _ = try await collections.deleteSingle(folder, activeID: one.id)
        preconditionFailure("An old swipe changed scope to All Libraries")
    } catch CollectionsStore.ItemError.stale {}
    let swipe = try await collections.deleteSingle(folder, activeID: nil)
    precondition(!swipe)
    try await collections.deleteSetlists([folder], activeID: nil)
    try await db.read { db in
        let contents = try SetlistItem.filter(Column("setlistID") == child.id).fetchCount(db)
        let remaining = try Setlist.fetchAll(db, keys: [folder.id!, nested.id!, child.id!])
        let score = try Score.fetchOne(db, key: scoreID)
        precondition(contents == 0 && remaining.isEmpty && score != nil)
    }
    print("PASS: scope and generation checks prevent stale swipes and hidden nested setlist cascades")
}

private func checkPlaceholderCounts(_ store: ScoreStore, _ one: ScoreLibrary, _ two: ScoreLibrary) async throws {
    let db = store.dbQueue
    let collections = CollectionsStore(dbQueue: db)
    func snapshot() throws -> LibrarySnapshot { try db.read { try LibrarySnapshot.load($0) } }
    let list = try await collections.createSetlist(title: "Intermissions")
    try await store.selectLibrary(one)
    let empty = try snapshot()
    precondition(empty.placeholderCounts.isEmpty)
    try await collections.appendPlaceholder("Pause", to: list.id!)
    let active = try snapshot()
    precondition(active.placeholderCounts == [one.id: 1])
    let assign = SetlistLibraryChange(original: active, libraryID: two.id)
    try await collections.editSetlists([list], title: nil, parentID: nil, libraryChange: assign)
    try await store.selectLibrary(nil)
    try await collections.appendPlaceholder("Pause", to: list.id!)
    let assigned = try snapshot()
    precondition(assigned.placeholderCounts == [one.id: 1, two.id: 2])
    let clear = SetlistLibraryChange(original: assigned, libraryID: nil)
    try await collections.editSetlists([list], title: nil, parentID: nil, libraryChange: clear)
    let cleared = try snapshot()
    precondition(cleared.placeholderCounts == assigned.placeholderCounts)
    func rows() throws -> [SetlistItem] {
        try db.read { try SetlistItem.filter(Column("setlistID") == list.id).order(Column("position")).fetchAll($0) }
    }
    let original = try rows()
    try await collections.reorderItems(Array(original.reversed()), in: cleared.destination(for: list))
    let moved = try rows()
    precondition(moved.map(\.id) == original.reversed().map(\.id))
    precondition(moved.allSatisfy { $0.placeholderTitle == "Pause" })
    try await collections.removeItems([original[1]], from: cleared.destination(for: list))
    let remaining = try snapshot()
    precondition(remaining.placeholderCounts == [one.id: 1, two.id: 1])
    let reassign = SetlistLibraryChange(original: remaining, libraryID: one.id)
    try await collections.editSetlists([list], title: nil, parentID: nil, libraryChange: reassign)
    try await store.deleteLibrary(one)
    let after = try rows()
    let final = try snapshot()
    precondition(after.count == 1 && after.first?.id == original[0].id && final.placeholderCounts == [two.id: 1])
    precondition(final.libraryID(forSetlist: list.id) == nil)
    try await collections.deleteSetlists([list], activeID: nil)
    let gone = try snapshot()
    precondition(gone.placeholderCounts.isEmpty)
    print("PASS: library counts by placeholder ID, assignment, unassignment, reorder, removal and cascade direction")
}

private func checkBookmarkCopies() async throws {
    let docs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: docs) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let lists = CollectionsStore(dbQueue: queue)
    let library = try await store.createLibrary(title: "Concert")
    try await store.selectLibrary(library)
    let url = docs.appendingPathComponent("Book.pdf")
    let bytes = fixturePDF("Book", pages: 3)
    try bytes.write(to: url)
    let id = try await store.registerImported(filenames: [url.lastPathComponent]).first!.id!
    // The host scanner does not inspect PDF page counts.
    try await queue.write { try $0.execute(sql: "UPDATE score SET pageCount = 3 WHERE id = ?", arguments: [id]) }
    let owner = try await queue.read { try Score.available.fetchOne($0)! }
    let document = AnnotationDocument(scoreID: id, sha256: owner.sha256, addedAt: owner.addedAt)
    try await lists.saveBookmark(nil, for: document, title: "Cue", startPage: 0, endPage: nil)
    try await lists.saveBookmark(nil, for: document, title: "Solo", startPage: 1, endPage: 2)
    let children = try await queue.read { db in
        try Score.availableEntries.filter(Column("parentScoreID") == id).order(Column("bookmarkStart")).fetchAll(db)
    }
    let page = children[0].id!, item = children[1].id!
    // The Libraries tab is absent for a Page, an Item and mixed selections.
    // Stale requests must roll back even when the parent is processed first.
    let before = try await queue.read { try LibrarySnapshot.load($0) }
    for child in children {
        try await rejectedLibraryEdit {
            try await store.setMembership(in: library, scores: [owner, child], included: false)
        }
        let direct = LibraryEdits(original: [child.id!: [library.id]], desired: [child.id!: []], openingMembers: before.scores)
        try await rejectedLibraryEdit {
            try await queue.write { try direct.apply(in: $0, scores: [child]) }
        }
    }
    let after = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(after == before)
    let order = [id, item, page, item]
    let list = try await lists.createSetlist(title: "Repeat", scoreIDs: order)
    try await lists.appendPlaceholder("Break", to: list.id!)
    func verify(_ count: Int, _ expected: [Int64]) async throws {
        try await queue.read { db in
            let ids = try Int64.fetchAll(db, sql: "SELECT itemID FROM library_setlist WHERE libraryID = ?", arguments: [library.id])
            precondition(ids.count == count)
            for listID in ids {
                let rows = try SetlistItem.filter(Column("setlistID") == listID).order(Column("position")).fetchAll(db)
                precondition(rows.compactMap(\.scoreID) == expected && rows.last?.placeholderTitle == "Break")
            }
            try db.checkForeignKeys()
        }
    }

    // Removing the parent via Info leaves only the placeholder in Concert.
    // Neither setlist occurrences nor a separate child-only assignment move.
    let other = try await store.createLibrary(title: "Independent")
    try await queue.write { db in
        try db.execute(sql: "INSERT INTO library_score VALUES (?, ?)", arguments: [other.id, item])
    }
    let remove = LibraryEdits(original: [id: [library.id]], desired: [id: []], openingMembers: before.scores)
    try await queue.write { db in
        try remove.apply(in: db, scores: [owner])
        let state = try LibrarySnapshot.load(db)
        precondition(state.scores == [other.id: [item]])
        precondition(state.placeholderCounts == [library.id: 1])
        precondition(state.libraryID(forSetlist: list.id) == library.id)
    }
    try await verify(1, order)
    try await store.setMembership(in: other, scores: [owner], included: false)
    let retained = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(retained.scores == [other.id: [item]])
    try await store.setMembership(in: library, scores: [owner], included: true)
    print("PASS: removing parent library membership unfiles linked bookmarks and preserves setlist occurrences")

    // Removing a parent also unfiles its children. Another window can add
    // those assignments via Setlist Info without changing the parent's own IDs.
    let current = try await queue.read { try LibrarySnapshot.load($0) }
    try await lists.editSetlists([list], title: nil, parentID: nil,
                                 libraryChange: SetlistLibraryChange(original: current, libraryID: nil))
    let opening = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(opening.scores[library.id] == [id])
    let stale = LibraryEdits(original: [id: [library.id]], desired: [id: []], openingMembers: opening.scores)
    try await lists.editSetlists([list], title: nil, parentID: nil,
                                 libraryChange: SetlistLibraryChange(original: opening, libraryID: library.id))
    let assigned = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(assigned.scores[library.id] == [id, page, item])
    try await rejectedLibraryEdit {
        var edited = owner
        edited.composer = "Stale"
        try await store.save([edited], originals: [owner], libraryEdits: stale)
    }
    try await queue.read { db in
        let state = try LibrarySnapshot.load(db)
        let score = try Score.fetchOne(db, key: id)
        precondition(state == assigned && score == owner)
    }
    try await verify(1, order)
    print("PASS: Info protects independent child assignments added by another window")

    // A shortened revision hides the Item without invalidating its occurrences.
    try await queue.write { try $0.execute(sql: "UPDATE score SET pageCount = 1 WHERE id = ?", arguments: [id]) }
    try await lists.duplicateSetlist(list, activeID: library.id)
    try await verify(2, order)
    try await queue.write { try $0.execute(sql: "UPDATE score SET pageCount = 3 WHERE id = ?", arguments: [id]) }
    try await store.delete(children[1])
    try await verify(2, [id, page])
    let unchanged = try Data(contentsOf: url)
    precondition(unchanged == bytes)
    let parent = try await queue.read { try Score.fetchOne($0, key: id)! }
    try await store.moveToTrash(parent)
    try await lists.duplicateSetlist(list, activeID: library.id)
    try await verify(3, [id, page])
    let trashed = try await queue.read { try Score.fetchOne($0, key: id)! }
    try await store.deletePermanently([trashed])
    try await verify(3, [])
    print("PASS: copied setlists retain unavailable bookmark occurrences and prune only deleted references")
}

private func checkExplicitLibraryRemoval() async throws {
    let queue = try AppDatabase.makeInMemory()
    let (owner, edit, originalRows) = try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt, pageCount)
            VALUES (1, 'J.pdf', 'J', CURRENT_TIMESTAMP, 'original', 8, CURRENT_TIMESTAMP, 4);
            INSERT INTO scoreLibrary VALUES (1,'Subset',0),(2,'Other',1);
            INSERT INTO library_score VALUES (1,1),(2,1);
            INSERT INTO pageBookmark(id,scoreID,title,startPage,endPage,createdAt)
            VALUES (11,1,'Item',1,2,CURRENT_TIMESTAMP),(12,1,'Page',0,NULL,CURRENT_TIMESTAMP);
            INSERT INTO setlist(id,title,createdAt) VALUES (1,'Concert',CURRENT_TIMESTAMP),(2,'Other',CURRENT_TIMESTAMP),(3,'Empty',CURRENT_TIMESTAMP);
            INSERT INTO library_setlist VALUES (1,1),(2,2),(1,3);
            INSERT INTO setlistItem(id,setlistID,scoreID,position,placeholderTitle)
            VALUES (1,1,1,0,NULL),(2,1,NULL,1,'Pause'),(3,1,1,2,NULL),
                   (4,1,(SELECT id FROM score WHERE bookmarkID=11),3,NULL),(5,2,1,0,NULL);
            """)
        let owner = try Score.available.fetchOne(db)!
        let plan = try LibraryRemovalPlan(scores: [owner], membership: LibrarySnapshot.load(db),
                                          entries: Score.availableEntries.fetchAll(db),
                                          lists: Setlist.fetchAll(db), items: SetlistItem.fetchAll(db))
        let edit = LibraryEdits(original: [1: [1, 2]], desired: [1: [2]],
                                openingMembers: plan.membership.scores, removalPlan: plan)
        return (owner, edit, plan.items)
    }
    for mutation in [
        "UPDATE setlistItem SET id = 99 WHERE id = 4",
        "INSERT INTO setlistItem(setlistID,scoreID,position) VALUES (1,1,4)",
        "DELETE FROM library_setlist WHERE itemID = 1",
        "UPDATE setlist SET title = 'Changed' WHERE id = 1",
        "UPDATE scoreLibrary SET title = 'Changed' WHERE id = 1",
        "INSERT INTO activeLibrary VALUES (1,2)",
        "DELETE FROM library_score WHERE libraryID = 1",
        "UPDATE pageBookmark SET endPage = 3 WHERE id = 11"
    ] {
        try await rejectedLibraryEdit {
            try await queue.write { db in
                try db.execute(sql: mutation)
                try edit.apply(in: db, scores: [owner])
            }
        }
    }
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    func save(_ changes: [Int64: Bool], rating: Int = 2) async throws {
        let plan = edit.removalPlan!
        let lists = SetlistMembershipEdits(destinations: plan.lists.map(plan.membership.destination(for:)),
                                          items: originalRows, changes: changes)
        var edited = owner
        edited.rating = rating
        try await store.save([edited], originals: [owner], renamePDFs: false,
                             libraryEdits: edit, setlistEdits: lists)
    }
    // A contradictory add, or a concurrent change after both boxes were
    // unchecked, must roll back setlists, library assignments and metadata.
    try await rejectedLibraryEdit { try await save([3: true]) }
    try await queue.write { db in
        try db.execute(sql: "UPDATE setlistItem SET placeholderTitle = 'New' WHERE id = 2")
    }
    try await rejectedLibraryEdit { try await save([1: false]) }
    try await queue.write { db in
        try db.execute(sql: "UPDATE setlistItem SET placeholderTitle = 'Pause' WHERE id = 2")
        let rows = try SetlistItem.fetchAll(db)
        let state = try LibrarySnapshot.load(db)
        let unchanged = try Score.fetchOne(db, key: 1)
        precondition(Set(rows) == Set(originalRows) && state == edit.removalPlan!.membership && unchanged == owner)
    }
    // Unchecking both the library and its setlist in the same Info draft
    // must not be mistaken for another writer deleting the same occurrences.
    try await save([1: false])
    try await rejectedLibraryEdit { try await save([1: false], rating: 3) }
    try await queue.write { db in
        let rating = try Score.fetchOne(db, key: 1)?.rating
        precondition(rating == 2)
        let state = try LibrarySnapshot.load(db)
        precondition(state.scores[1] == nil && state.scores[2]?.contains(1) == true)
        precondition(state.placeholderCounts == [1: 1])
        precondition(state.setlists == [1: [1, 3], 2: [2]])
        let restore = LibraryEdits(original: [1: [2]], desired: [1: [1, 2]], openingMembers: state.scores)
        try restore.apply(in: db, scores: [owner])
        let retained = try SetlistItem.fetchAll(db)
        precondition(Set(retained) == Set(originalRows.filter { $0.id == 2 || $0.id == 5 }))
        let entries = try Score.availableEntries.fetchCount(db)
        precondition(entries == 3)
        try db.checkForeignKeys()
    }
    print("PASS: overlapping Info and named removals check the opening snapshot, keeps pauses and other lists, no resurrection")
}

private func checkPitchSettings() async throws {
    let docs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: docs) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let names = ["Mark.pdf", "Other.pdf"]
    let bytes = fixturePDF("Mark", pages: 1)
    for name in names { try bytes.write(to: docs.appendingPathComponent(name)) }
    let scores = try await store.registerImported(filenames: names)
    let mark = scores[0], other = scores[1]
    func current(_ score: Score) throws -> Score {
        try queue.read { try Score.fetchOne($0, key: score.id)! }
    }
    let sharp = PitchPipeSetting(noteIndex: 1, octaveShift: 0, isF: false)!
    let e = PitchPipeSetting(noteIndex: 4, octaveShift: 0, isF: false)!
    precondition(mark.pitchSetting == nil && other.pitchSetting == nil)
    try store.updatePitchSetting(e, for: mark)
    try await store.updateTempo(87, for: mark)
    try store.updatePitchSetting(sharp, for: mark)
    let untouched = try current(other)
    precondition(untouched == other)
    try store.updatePitchSetting(e, for: other)
    var draft = mark
    draft.composer = "New"
    try await store.save([draft], originals: [mark])
    let saved = try current(mark), second = try current(other)
    precondition(saved.pitchSetting == sharp.rawValue && saved.tempo == 87 && saved.composer == "New")
    precondition(second.pitchSetting == e.rawValue)
    var stale = saved
    stale.addedAt = saved.addedAt.addingTimeInterval(-10)
    let reused = stale
    try await rejectedLibraryEdit { try store.updatePitchSetting(e, for: reused) }
    try await queue.write { db in
        try db.execute(sql: "CREATE TEMP TRIGGER skipPitch BEFORE UPDATE OF pitchSetting ON score BEGIN SELECT RAISE(IGNORE); END")
    }
    try store.updatePitchSetting(sharp, for: saved) // idempotent
    try await rejectedLibraryEdit { try store.updatePitchSetting(e, for: saved) }
    let after = try current(mark)
    precondition(after == saved)
    let source = try Data(contentsOf: docs.appendingPathComponent(mark.filename))
    precondition(source == bytes)
    print("PASS: per-score pitch survives rapid edits and unrelated saves, rejects stale and ignored updates")
}
