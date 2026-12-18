import Foundation
import GRDB

private func checkIndexMetadata() async throws {
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue)
    let store = CollectionsStore(dbQueue: queue)
    let date = Date(timeIntervalSince1970: 100)
    let document = AnnotationDocument(scoreID: 1, sha256: "book", addedAt: date)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt, composer, rating, difficulty)
            VALUES(1, 'Book.pdf', 'Book', 4, ?, 'book', 100, CURRENT_TIMESTAMP, 'Inherited', 4, 3)
            """, arguments: [date])
    }
    let parent = try await queue.read { try Score.fetchOne($0, key: 1)! }
    let item = BookmarkIndexEntry(title: "Range", start: 0, end: 2, composer: "QA Composer",
                                  genres: "QA Genre", tags: "QA Tag", labels: "QA Label",
                                  reference: "QA Ref", rating: 3, difficulty: 2)
    let page = BookmarkIndexEntry(title: "Page", start: 3, end: nil)
    let stale = AnnotationDocument(scoreID: 1, sha256: "book", addedAt: date.addingTimeInterval(1))
    do {
        try await store.importBookmarkRanges([item, page], for: stale)
        preconditionFailure("Imported Item metadata into a replacement score")
    } catch ReaderStorage.Conflict.score {}
    for bad in [BookmarkIndexEntry(title: "Page", start: 3, end: nil, rating: 0),
                .init(title: "Rating", start: 0, end: 1, rating: 6),
                .init(title: "Difficulty", start: 0, end: 1, difficulty: -1),
                .init(title: "Text", start: 0, end: 1, tags: "Bad\0tag")] {
        do {
            try await store.importBookmarkRanges([item, page, bad], for: document)
            preconditionFailure("Imported unsupported metadata")
        } catch CollectionsStore.BookmarkError.unsupportedMetadata {}
    }
    try await queue.read { db in
        let count = try PageBookmark.fetchCount(db)
        let scores = try Score.fetchAll(db)
        precondition(count == 0 && scores == [parent])
    }
    let partial = BookmarkIndexEntry(title: "Range", start: 0, end: 2, rating: 0, difficulty: 0)
    try await store.importBookmarkRanges([item, page, partial], for: document)
    try await queue.read { db in
        let scores = try Score.order(Column("id")).fetchAll(db)
        precondition(scores.count == 4 && scores[0] == parent)
        let imported = scores[1]
        precondition(imported.isItemBookmark && imported.documentRange == 0..<3)
        precondition(imported.composer == item.composer && imported.genres == item.genres && imported.tags == item.tags)
        precondition(imported.labels == item.labels && imported.reference == item.reference)
        precondition(imported.rating == 3 && imported.difficulty == 2)
        precondition(!scores[2].isItemBookmark && scores[2].composer == parent.composer && scores[2].rating == 4)
        precondition(scores[3].composer == parent.composer && scores[3].rating == 0 && scores[3].difficulty == 0)
    }
    try await checkIndexVisibility(in: queue, parent: parent, document: document, item: item, page: page)
    print("PASS: Item index metadata, inheritance, mixed rollback and stale parent")
}

private func checkIndexVisibility(in queue: DatabaseQueue, parent: Score, document: AnnotationDocument,
                                  item: BookmarkIndexEntry, page: BookmarkIndexEntry) async throws {
    let store = CollectionsStore(dbQueue: queue)
    let library = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let named = try await library.createLibrary(title: "Solo")
    let original = try await queue.read { try Score.order(Column("id")).fetchAll($0) }
    // An intentional second import may repeat titles and ranges. Keep both
    // sets of IDs and the unrelated Item with its own metadata.
    try await store.importBookmarkRanges([item, page], for: document)
    let (entries, marks) = try await queue.read { db in
        try (Score.order(Column("id")).fetchAll(db), PageBookmark.order(Column("id")).fetchAll(db))
    }
    precondition(entries.count == 6 && entries.starts(with: original) && marks.count == 5)
    let projected = entries[4].id!, hidden = entries[5].id!
    let list = try await store.createSetlist(title: "Complete", scoreIDs: [original[1].id!, projected, hidden, hidden])
    let solo = try await store.createSetlist(title: "Solo", scoreIDs: [projected])
    let snapshot = try await queue.read { try LibrarySnapshot.load($0) }
    try await store.editSetlists([solo], title: nil, parentID: nil,
        libraryChange: SetlistLibraryChange(original: snapshot, libraryID: named.id))
    let empty = try await library.createLibrary(title: "Empty")
    try await library.selectLibrary(empty)
    do {
        try await store.importBookmarkRanges([item, page], for: document)
        preconditionFailure("Imported an index after the parent became hidden")
    } catch CollectionsStore.BookmarkError.stale {}
    // Only one Item is visible. A selection from All Libraries is now stale.
    try await library.selectLibrary(named)
    do {
        try await store.cloneBookmarks([marks[3]], for: document, activeID: nil)
        preconditionFailure("Cloned after switching libraries")
    } catch CollectionsStore.BookmarkError.stale {}
    do {
        try await store.deleteBookmarks([marks[3]], for: document, activeID: nil)
        preconditionFailure("Deleted a still-visible Item after switching libraries")
    } catch CollectionsStore.BookmarkError.stale {}
    for selection in [[marks[3], marks[4]], [marks[0]]] {
        do {
            try await store.cloneBookmarks(selection, for: document, activeID: named.id)
            preconditionFailure("Cloned a hidden sibling")
        } catch CollectionsStore.BookmarkError.stale {}
    }
    do {
        try await store.deleteBookmarks([marks[3], marks[4]], for: document, activeID: named.id)
        preconditionFailure("A stale mixed selection deleted a hidden Page")
    } catch CollectionsStore.BookmarkError.stale {}
    do {
        try await store.saveBookmark(marks[0], for: document, title: "Other", startPage: 0, endPage: 2)
        preconditionFailure("Edited a hidden namesake")
    } catch CollectionsStore.BookmarkError.stale {}
    try await queue.read { db in
        let live = try Score.order(Column("id")).fetchAll(db)
        let state = try LibrarySnapshot.load(db)
        precondition(live == entries && state.scores[named.id] == [projected])
    }
    do {
        try await library.moveToTrash([entries[4], original[1]])
        preconditionFailure("All Scores deleted a hidden sibling and its setlist occurrences")
    } catch CollectionsStore.BookmarkError.stale {}
    try await store.deleteBookmarks([marks[3]], for: document, activeID: named.id)
    try await queue.read { db in
        let kept = try Score.order(Column("id")).fetchAll(db)
        let remaining = try SetlistItem.order(Column("position")).fetchAll(db)
        precondition(kept == entries.filter { $0.id != projected })
        precondition(remaining.allSatisfy { $0.setlistID == list.id })
        precondition(remaining.map(\.scoreID) == [original[1].id!, hidden, hidden])
        try db.checkForeignKeys()
    }
    // A document loaded through assigned children can still receive
    // an index. New entries continue to inherit the parent's assignments.
    let current = try await queue.read { try LibrarySnapshot.load($0) }
    try await store.editSetlists([list], title: nil, parentID: nil,
        libraryChange: SetlistLibraryChange(original: current, libraryID: named.id))
    try await store.importBookmarkRanges([item, page], for: document)
    try await queue.read { db in
        let count = try PageBookmark.fetchCount(db)
        let state = try LibrarySnapshot.load(db)
        precondition(count == 6 && state.scores[named.id] == [original[1].id!, hidden])
    }
    // Filing the physical score exposes its other bookmarks without
    // requiring separate explicit assignments for each virtual entry.
    try await library.setMembership(in: named, scores: [parent], included: true)
    try await store.saveBookmark(marks[2], for: document, title: "Updated", startPage: 0, endPage: 2)
    print("PASS: repeated index import, stale mixed removal, child-only scope and retained sibling occurrences")
}

private func checkBookmarkClones() async throws {
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue)
    let store = CollectionsStore(dbQueue: queue)
    let date = Date(timeIntervalSince1970: 100)
    let document = AnnotationDocument(scoreID: 1, sha256: "book", addedAt: date)
    let marks = try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt, composer)
            VALUES(1, 'Book.pdf', 'Book', 4, ?, 'book', 100, CURRENT_TIMESTAMP, 'Original');
            INSERT INTO pageBookmark(id, scoreID, title, startPage, endPage, createdAt) VALUES
                (11, 1, 'Item', 0, 1, CURRENT_TIMESTAMP), (12, 1, 'Page', 3, NULL, CURRENT_TIMESTAMP);
            """, arguments: [date])
        return try PageBookmark.order(Column("id")).fetchAll(db)
    }
    func reject(_ selected: [PageBookmark], activeID: Int64? = nil) async throws {
        do {
            try await store.cloneBookmarks(selected, for: document, activeID: activeID)
            preconditionFailure("Cloned stale bookmarks")
        } catch CollectionsStore.BookmarkError.stale {}
        catch ReaderStorage.Conflict.score {}
    }
    func execute(_ sql: String) async throws { try await queue.write { db in try db.execute(sql: sql) } }
    try await reject([marks[0], marks[0]])
    try await execute("UPDATE score SET sha256 = 'new' WHERE id = 1")
    try await reject(marks)
    try await execute("UPDATE score SET sha256 = 'book', pageCount = 2 WHERE id = 1")
    do {
        try await store.cloneBookmarks(marks, for: document, activeID: nil)
        preconditionFailure("Accepted out-of-range Page")
    } catch CollectionsStore.BookmarkError.invalidRange {}
    try await execute("UPDATE score SET pageCount = 4 WHERE id = 1")
    try await execute("UPDATE pageBookmark SET title = 'Changed' WHERE id = 12")
    try await reject(marks)
    try await execute("UPDATE pageBookmark SET title = 'Page', startPage = 2 WHERE id = 12")
    try await reject(marks)
    try await execute("UPDATE pageBookmark SET startPage = 3 WHERE id = 12")
    let unchanged = try await queue.read { db in try PageBookmark.order(Column("id")).fetchAll(db) }
    precondition(unchanged == marks)

    // A filename change alone keeps the captured physical generation valid.
    try await execute("UPDATE score SET filename = 'Renamed.pdf' WHERE id = 1")
    try await store.cloneBookmarks([marks[0]], for: document, activeID: nil)
    try await queue.read { db in
        let live = try PageBookmark.order(Column("id")).fetchAll(db)
        let entry = try Score.filter(Column("bookmarkID") == live.last!.id).fetchOne(db)!
        precondition(live.count == 3 && live.starts(with: marks))
        precondition(entry.parentFilename == "Renamed.pdf")
        precondition(entry.title == "Item 2" && entry.documentRange == 0..<2 && entry.composer == "Original")
        try db.checkForeignKeys()
    }
    try await checkCloneSequence(store, document, source: marks[0])
    try await store.deleteBookmarks([marks[1]], for: document, activeID: nil)
    try await reject(marks)
    print("PASS: atomic bookmark clones, stale parent, range, renamed and removed sources")
}

private func checkCloneSequence(_ store: CollectionsStore, _ document: AnnotationDocument, source: PageBookmark) async throws {
    let queue = store.dbQueue
    func latest() async throws -> PageBookmark {
        try await queue.read { db in try PageBookmark.order(Column("id").desc).fetchOne(db)! }
    }
    func clone(_ selection: [PageBookmark]) async throws {
        try await store.cloneBookmarks(selection, for: document, activeID: nil)
    }
    let second = try await latest()
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET reference = 'Clone only', composer = NULL WHERE bookmarkID = ?",
                       arguments: [second.id])
    }
    try await clone([second, source])
    let third = try await queue.read { db in
        try PageBookmark.filter(Column("title") == "Item 3").fetchOne(db)!
    }
    try await store.saveBookmark(nil, for: document, title: "Item 5", startPage: 1, endPage: nil)
    let page = try await latest()
    try await clone([source, page])
    // A failure while copying the second Item's metadata must roll back
    // the earlier Page, both virtual scores and all trigger effects.
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER fail_clone BEFORE UPDATE OF reference ON score
            WHEN NEW.title = 'Item 9' BEGIN SELECT RAISE(ABORT, 'Injected clone failure'); END;
            """)
    }
    do { try await clone([page, second]); preconditionFailure("Missing rollback") }
    catch let error as DatabaseError { precondition(error.message == "Injected clone failure") }
    try await queue.write { db in try db.execute(sql: "DROP TRIGGER fail_clone") }
    try await clone([page, second])
    try await queue.read { db in
        let scores = try Score.filter(Column("parentScoreID") == 1).order(Column("id")).fetchAll(db)
        precondition(scores.map(\.title) == ["Item", "Page"] + (2...9).map { "Item \($0)" })
        for (index, entry) in scores.enumerated() {
            let edited = [2, 3, 9].contains(index)
            precondition(entry.reference == (edited ? "Clone only" : nil))
            precondition(entry.composer == (edited ? nil : "Original"))
            precondition(entry.isItemBookmark == ![1, 5, 7, 8].contains(index))
        }
        try db.checkForeignKeys()
    }
    try await store.deleteBookmarks([second], for: document, activeID: nil)
    try await clone([third, source])
    try await store.saveBookmark(nil, for: document, title: "Allegro 23", startPage: 1, endPage: nil)
    try await clone([latest()])
    let titles = try await queue.read { db in try String.fetchAll(db, sql: "SELECT title FROM pageBookmark ORDER BY id") }
    precondition(titles.suffix(4) == ["Item 10", "Item 2", "Allegro 23", "Allegro 24"])
}

private func checkFlagDeletionScope() async throws {
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue)
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO scoreLibrary(id, title, position) VALUES(1, 'Parts', 0);
            INSERT INTO activeLibrary VALUES(1, 1);
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt)
            VALUES(1, 'A.pdf', 'A', 2, CURRENT_TIMESTAMP, 'a', 1, CURRENT_TIMESTAMP),
                  (2, 'B.pdf', 'B', 2, CURRENT_TIMESTAMP, 'b', 1, CURRENT_TIMESTAMP);
            """)
    }
    let library = try await queue.read { try ScoreLibrary.fetchOne($0, key: 1)! }
    let scores = try await queue.read { try Score.available.order(Column("id")).fetchAll($0) }
    for score in scores { try await store.toggleFlag(on: score, page: 0) }
    let flags = try await queue.read { try PageFlag.order(Column("id")).fetchAll($0) }
    precondition(flags.count == 2)
    let byID = Dictionary(uniqueKeysWithValues: scores.map { ($0.id!, $0) })
    func snapshot(_ rows: [PageFlag]) -> ScoreStore.FlagDeletion {
        .init(rows, activeID: library.id, scoresByID: byID)
    }
    func allFlags() async throws -> [PageFlag] {
        try await queue.read { try PageFlag.order(Column("id")).fetchAll($0) }
    }
    func reject(_ request: ScoreStore.FlagDeletion) async throws {
        let before = try await allFlags()
        do {
            try await store.deleteFlags(request)
            preconditionFailure("Accepted a stale flag selection")
        } catch ScoreStore.FlagError.stale {}
        let after = try await allFlags()
        precondition(after == before)
    }
    func execute(_ sql: String) async throws {
        try await queue.write { try $0.execute(sql: sql) }
    }

    let original = snapshot(flags)
    try await reject(snapshot([flags[0], flags[0]]))
    try await store.setMembership(in: library, scores: [scores[1]], included: false)
    let membership = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(membership.activeID == 1 && membership.scores[1] == [1])
    try await reject(original)
    try await store.setMembership(in: library, scores: [scores[1]], included: true)

    // Both flags are still visible in a different active library.
    try await execute("""
        INSERT INTO scoreLibrary VALUES(2, 'Other', 1);
        INSERT INTO library_score VALUES(2, 1), (2, 2);
        UPDATE activeLibrary SET libraryID = 2;
        """)
    try await reject(original)
    try await execute("UPDATE activeLibrary SET libraryID = 1")

    // Simulate a replaced row with the same primary key, then a changed
    // document generation with its original flag rows still intact.
    try await execute("UPDATE pageFlag SET page = 1 WHERE scoreID = 2")
    try await reject(original)
    try await execute("UPDATE pageFlag SET page = 0 WHERE scoreID = 2; UPDATE score SET sha256 = 'new' WHERE id = 2")
    try await reject(original)
    try await execute("UPDATE score SET sha256 = 'b' WHERE id = 2")
    try await store.toggleFlag(on: scores[1], page: 0)
    try await store.toggleFlag(on: scores[1], page: 0)
    let current = try await allFlags()
    precondition(current.count == 2 && current[1].id != flags[1].id)
    try await reject(original)

    // Only a live Item can expose the hidden parent's flags.
    try await execute("""
        INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
        VALUES(2, 'Item', 0, 1, CURRENT_TIMESTAMP);
        DELETE FROM library_score WHERE libraryID = 1 AND itemID = 2;
        UPDATE score SET pageCount = 1 WHERE id = 2;
        """)
    try await reject(snapshot(current))
    try await execute("""
        UPDATE score SET pageCount = 2 WHERE id = 2;
        INSERT INTO setlist(id, title, createdAt) VALUES(1, 'Music', CURRENT_TIMESTAMP);
        INSERT INTO setlistItem(setlistID, scoreID, position) VALUES(1, 1, 0), (1, 2, 1);
        """)
    let request = snapshot(current)
    let items = try await queue.read { try SetlistItem.order(Column("id")).fetchAll($0) }
    try await store.toggleFlag(on: scores[0], page: 1)
    try await store.deleteFlags(request)
    let remaining = try await allFlags()
    precondition(remaining.count == 1 && remaining[0].scoreID == 1 && remaining[0].page == 1)
    let retained = try await queue.read { try SetlistItem.order(Column("id")).fetchAll($0) }
    precondition(items.count == 2 && retained == items)
    try await execute("DELETE FROM activeLibrary")
    try await store.deleteFlags(.init(remaining, activeID: nil, scoresByID: byID))
    let cleared = try await allFlags()
    precondition(cleared.isEmpty)
    print("PASS: atomic flag deletion, scope, row and document identity, dormant and live child access")
}

private func checkManualBookmarkDefaults(upgrading: Bool) async throws {
    let queue = try DatabaseQueue()
    let migrator = AppDatabase.migrator
    if upgrading { try migrator.migrate(queue, upTo: "score-libraries") }
    else { try migrator.migrate(queue) }

    let date = Date(timeIntervalSince1970: 100)
    let document = AnnotationDocument(scoreID: 1, sha256: "book", addedAt: date)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt,
                composer, genres, tags, labels, reference, rating, difficulty, durationSeconds, tempo, musicalKey)
            VALUES(1, 'Manual.pdf', 'Manual', 4, ?, 'book', 100, CURRENT_TIMESTAMP,
                'Composer', 'Genre', 'Tag', 'Label', 'Reference', 4, 3, 90, 101, 'C');
            INSERT INTO scoreLibrary VALUES(1, 'Library', 0);
            INSERT INTO library_score VALUES(1, 1);
            """, arguments: [date])
        if upgrading {
            try db.execute(sql: """
                INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
                VALUES(1, 'Before upgrade', 1, 2, CURRENT_TIMESTAMP)
                """)
        }
    }
    if upgrading { try migrator.migrate(queue) }

    let store = CollectionsStore(dbQueue: queue)
    let originalParent = try await queue.read { try Score.fetchOne($0, key: 1)! }
    try await store.saveBookmark(nil, for: document, title: "Page", startPage: 2, endPage: nil)
    try await store.saveBookmark(nil, for: document, title: "Single", startPage: 3, endPage: 3)
    try await store.saveBookmark(nil, for: document, title: "Range", startPage: 1, endPage: 3)

    @Sendable func expectManualDefaults(_ score: Score, range: Range<Int>, isItem: Bool) {
        precondition(score.isItemBookmark == isItem && score.documentRange == range)
        precondition(score.composer == "Composer" && score.genres == "Genre")
        precondition(score.tags == "Tag" && score.labels == "Label")
        precondition(score.reference == nil && score.rating == 0 && score.difficulty == 0)
        precondition(score.durationSeconds == nil && score.tempo == nil && score.musicalKey == nil)
    }

    let page = try await queue.read { db in
        let entries = try Score.availableEntries.order(Column("id")).fetchAll(db)
        let manual = Array(entries.suffix(3))
        precondition(entries.count == (upgrading ? 5 : 4) && entries[0] == originalParent)
        if upgrading {
            let old = entries[1]
            precondition(old.title == "Before upgrade" && old.reference == "Reference")
            precondition(old.rating == 4 && old.difficulty == 3 && old.tempo == 101 && old.musicalKey == "C")
        }
        expectManualDefaults(manual[0], range: 2..<3, isItem: false)
        expectManualDefaults(manual[1], range: 3..<4, isItem: true)
        expectManualDefaults(manual[2], range: 1..<4, isItem: true)
        for entry in manual {
            let current = try entry.currentDocument(in: db)
            precondition(current == entry && entry.parentScoreID == originalParent.id)
            let libraries = try Int.fetchAll(db, sql: "SELECT libraryID FROM library_score WHERE itemID = ?",
                                             arguments: [entry.id])
            precondition(libraries == [1])
        }
        return try PageBookmark.fetchOne(db, key: manual[0].bookmarkID)!
    }

    try await store.saveBookmark(page, for: document, title: "Converted", startPage: 1, endPage: 2)
    let convertedPage = try await queue.write { db in
        let converted = try Score.availableEntries.filter(Column("bookmarkID") == page.id).fetchOne(db)!
        expectManualDefaults(converted, range: 1..<3, isItem: true)
        try db.execute(sql: """
            UPDATE score SET reference = 'Explicit', rating = 2, difficulty = 1,
                durationSeconds = 45, tempo = 99, musicalKey = 'A' WHERE bookmarkID = ?
            """, arguments: [page.id])
        return try PageBookmark.fetchOne(db, key: page.id)!
    }
    try await store.saveBookmark(convertedPage, for: document, title: "Page again", startPage: 2, endPage: nil)
    try await queue.read { db in
        let edited = try Score.availableEntries.filter(Column("bookmarkID") == page.id).fetchOne(db)!
        precondition(!edited.isItemBookmark && edited.documentRange == 2..<3)
        precondition(edited.reference == "Explicit" && edited.rating == 2 && edited.difficulty == 1)
        precondition(edited.durationSeconds == 45 && edited.tempo == 99 && edited.musicalKey == "A")
    }

    let before = try await queue.write { db in
        try db.execute(sql: "DROP TRIGGER bookmark_create")
        return try PageBookmark.fetchCount(db)
    }
    do {
        try await store.saveBookmark(nil, for: document, title: "Missing entry", startPage: 0, endPage: nil)
        preconditionFailure("Saved a bookmark without its derived entry")
    } catch CollectionsStore.BookmarkError.stale {}
    let after = try await queue.read { try PageBookmark.fetchCount($0) }
    precondition(after == before)
}

func checkBookmarkStorage() async throws {
    try await checkManualBookmarkDefaults(upgrading: false)
    try await checkManualBookmarkDefaults(upgrading: true)
    print("PASS: manual bookmark defaults on fresh and upgraded databases, conversion and rollback")
    try await checkFlagDeletionScope()
    try await checkBookmarkClones()
    try await checkIndexMetadata()
    let queue = try DatabaseQueue()
    let migrator = AppDatabase.migrator
    try migrator.migrate(queue, upTo: "score-libraries")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt,
                legacyPDFLength, composer, tags, genres, labels, difficulty, tempo, rating, musicalKey, reference, durationSeconds)
            VALUES(1, 'Book.pdf', 'Book', 5, '2024-01-01', 'abc', 123, CURRENT_TIMESTAMP,
                100, 'Composer', 'Tag', 'Genre', 'Label', 2, 101, 4, 'C', 'Reference', 90);
            INSERT INTO scoreLibrary VALUES(1, 'Library', 0), (2, 'Other', 1), (3, 'Active', 2);
            INSERT INTO library_score VALUES(1, 1), (2, 1);
            INSERT INTO activeLibrary VALUES(1, 3);
            INSERT INTO pageBookmark(id, scoreID, title, startPage, endPage, createdAt)
            VALUES(11, 1, 'Part', 1, 3, '2025-02-01');
            """)
    }
    try migrator.migrate(queue)
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let item = try await queue.read { db in
        try Score.availableEntries.filter(Column("bookmarkID") == 11).fetchOne(db)!
    }
    try await store.toggleFlag(on: item, page: 2)
    let flags = try await queue.read { db in try PageFlag.fetchAll(db) }
    precondition(flags.count == 1 && flags[0].scoreID == 1 && flags[0].page == 2)

    func rejectFlag(_ page: Int) async throws {
        do {
            try await store.toggleFlag(on: item, page: page)
            preconditionFailure("Flag changed via a stale or out-of-range bookmark")
        } catch CocoaError.fileReadUnknown {}
    }
    try await rejectFlag(0)
    try await queue.write { db in try db.execute(sql: "UPDATE pageBookmark SET startPage = 2 WHERE id = 11") }
    try await rejectFlag(2)
    try await queue.write { db in
        try db.execute(sql: """
            UPDATE pageBookmark SET startPage = 1 WHERE id = 11;
            UPDATE score SET addedAt = '2026-01-01' WHERE id = 1;
            """)
    }
    try await rejectFlag(2)
    try await queue.write { db in try db.execute(sql: "UPDATE score SET addedAt = '2024-01-01' WHERE id = 1") }
    let unchangedFlags = try await queue.read { db in try PageFlag.fetchAll(db) }
    precondition(unchangedFlags == flags)
    try await store.toggleFlag(on: item, page: 2)
    let cleared = try await queue.read { db in try PageFlag.fetchCount(db) }
    precondition(cleared == 0)
    print("PASS: bookmark flags use the physical page and reject stale range or parent")
    try await queue.write { db in
        try db.execute(sql: "PRAGMA recursive_triggers = ON")
        func entry(_ id: Int64) throws -> Score {
            try Score.availableEntries.filter(Column("bookmarkID") == id).fetchOne(db)!
        }
        func stale(_ score: Score) throws {
            do {
                _ = try score.currentDocument(in: db)
                preconditionFailure("Accepted stale bookmark")
            } catch CocoaError.fileReadUnknown {}
        }
        let parent = try Score.available.fetchAll(db)
        precondition(parent.count == 1 && parent[0].documentRange == 0..<5)
        let original = try entry(11)
        let id = original.id!
        precondition(original.isItemBookmark && original.documentID == 1 && original.filename == ".Bookmarks/11")
        precondition(original.documentRange == 1..<4 && original.documentAddedAt == parent[0].addedAt)
        precondition(original.addedAt != parent[0].addedAt && original.documentFilename == "Book.pdf")
        precondition(original.title == "Part" && original.composer == "Composer" && original.reference == "Reference")
        precondition(original.tags == "Tag" && original.genres == "Genre" && original.labels == "Label")
        precondition(original.difficulty == 2 && original.rating == 4 && original.tempo == 101)
        precondition(original.musicalKey == "C" && original.durationSeconds == nil && original.legacyPDFLength == 100)
        _ = try original.currentDocument(in: db)
        try db.execute(sql: """
            INSERT INTO pageBookmark(id, scoreID, title, startPage, createdAt) VALUES(12, 1, 'Page', 4, CURRENT_TIMESTAMP);
            INSERT INTO setlist(id, title, createdAt) VALUES(1, 'Set', CURRENT_TIMESTAMP);
            INSERT INTO setlistItem(setlistID, scoreID, position)
            SELECT 1, id, id FROM score;
            INSERT INTO setlistItem(setlistID, scoreID, position) VALUES(1, ?, 9);
            """, arguments: [id])
        let page = try entry(12)
        precondition(page.isBookmark && !page.isItemBookmark && page.documentRange == 4..<5)
        try checkSidecar(db, filename: "Book.pdf", pages: [2, 5], end: 4)
        let members = try LibrarySnapshot.load(db).scores
        let expected: Set<Int64> = [1, id, page.id!]
        precondition(members == [1: expected, 2: expected])
        do {
            try db.execute(sql: """
                INSERT INTO pageBookmark(scoreID, title, startPage, createdAt) VALUES(?, 'Nested', 0, CURRENT_TIMESTAMP)
                """, arguments: [id])
            preconditionFailure("Accepted nested bookmark")
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {}

        var edit = original
        edit.title = "Own metadata"
        edit.composer = "Other"
        edit.lastPage = 2
        edit.coverPage = 2
        edit.lastHalf = 1
        edit.bookmarkStart = 2
        try edit.update(db)
        let linked = try Row.fetchOne(db, sql: "SELECT title, startPage FROM pageBookmark WHERE id = 11")!
        precondition(linked["title"] as String == edit.title && linked["startPage"] as Int == 2)
        let shorter = try entry(11)
        precondition(shorter.id == id && shorter.documentRange == 2..<4 && shorter.lastPage == 1)
        precondition(shorter.coverPage == 1 && shorter.lastHalf == 0)
        try stale(original)
        try db.execute(sql: "UPDATE pageBookmark SET title = 'Cue', startPage = 0, endPage = NULL WHERE id = 11")
        let cue = try entry(11)
        precondition(cue.id == id && cue.title == "Cue" && cue.documentRange == 0..<1 && cue.composer == "Other")
        precondition(cue.lastPage == 0 && cue.coverPage == 0 && !cue.isItemBookmark)
        let unchanged = try Score.available.fetchAll(db)
        precondition(unchanged == parent)

        try db.execute(sql: "UPDATE score SET pageCount = 3 WHERE id = 1")
        try stale(page)
        let visible = try Score.availableEntries.fetchCount(db)
        precondition(visible == 2)
        try checkSidecar(db, filename: "Book.pdf", pages: [1])
        try db.execute(sql: "UPDATE score SET pageCount = 5 WHERE id = 1")
        _ = try page.currentDocument(in: db)
        for column in ["deletedAt = CURRENT_TIMESTAMP", "missingFilename = filename"] {
            try db.execute(sql: "UPDATE score SET \(column) WHERE id = 1")
            let count = try Score.availableEntries.fetchCount(db)
            precondition(count == 0)
            try checkSidecar(db, filename: nil, pages: [])
            try stale(cue)
            try db.execute(sql: "UPDATE score SET deletedAt = NULL, missingFilename = NULL WHERE id = 1")
            _ = try cue.currentDocument(in: db)
        }
        try db.execute(sql: "UPDATE score SET addedAt = '2026-01-01' WHERE id = 1")
        try stale(cue)
        let restored = try entry(11)
        try db.execute(sql: """
            UPDATE score SET filename = 'Revised.pdf', sha256 = 'new', legacyPDFLength = NULL,
                fileSize = 245, modifiedAt = '2026-02-01', composer = 'Revised' WHERE id = 1
            """)
        try stale(restored)
        let latest = try entry(11)
        _ = try latest.currentDocument(in: db)
        precondition(latest.id == id && latest.documentFilename == "Revised.pdf" && latest.sha256 == "new")
        precondition(latest.fileSize == 245 && latest.legacyPDFLength == nil && latest.composer == "Other")
        try checkSidecar(db, filename: "Revised.pdf", pages: [1, 5])
        let paper = try Score.available.fetchAll(db)
        try db.execute(sql: "DELETE FROM pageBookmark WHERE id = 11")
        let occurrences = try Int64.fetchAll(db, sql: "SELECT scoreID FROM setlistItem ORDER BY position")
        precondition(occurrences == [1, page.id!])
        let freshPage = try entry(12)
        _ = try freshPage.delete(db)
        let bookmarks = try Int.fetchOne(db, sql: "SELECT count(*) FROM pageBookmark")
        let remaining = try Score.fetchAll(db)
        precondition(bookmarks == 0 && remaining == paper)
        try db.execute(sql: """
            INSERT INTO pageBookmark(scoreID, title, startPage, createdAt) VALUES(1, 'Page', 0, CURRENT_TIMESTAMP);
            DELETE FROM score WHERE id = 1;
            """)
        let total = try Score.fetchCount(db)
        precondition(total == 0)
        try db.checkForeignKeys()
    }
    // A scan must never reserve a missing filename for the logical entry,
    // even when the scanner can match a paper by the same digest.
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("Original.pdf")
    let bytes = Data("Unique source".utf8)
    try bytes.write(to: url)
    let scanner = ScoreScanner(dbQueue: queue, documentsURL: directory) { input in
        ScannedFile(file: input, sha256: "test", pageCount: 4, firstPageNumber: nil, title: "Score", composer: nil)
    }
    let score = try await scanner.registerImported(filenames: [url.lastPathComponent])[0]
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
            VALUES(?, 'Part', 2, 3, CURRENT_TIMESTAMP)
            """, arguments: [score.id])
    }
    try await scanner.rescan()
    try await queue.write { db in
        let visible = try Score.availableEntries.order(Column("id")).fetchAll(db)
        precondition(visible.count == 2 && visible[1].documentID == score.id && visible[1].documentRange == 2..<4)
        _ = try visible[1].delete(db)
    }
    try await scanner.rescan()
    let data = try Data(contentsOf: url)
    let remaining = try await queue.read { db in try Score.fetchAll(db) }
    precondition(data == bytes && remaining == [score])
    try await checkBookmarkMemberships()
    print("PASS: bookmark migration, independent metadata, two-way edits, paper recovery and scoped deletion")
}

private func checkBookmarkMemberships() async throws {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: directory) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: directory)
    let scanner = ScoreScanner(dbQueue: queue, documentsURL: directory) { file in
        ScannedFile(file: file, sha256: try FileHash.sha256(of: file.url), pageCount: 4,
                    firstPageNumber: nil, title: file.name, composer: nil)
    }
    let names = ["Parent.pdf", "Other.pdf"]
    for name in names { try Data(name.utf8).write(to: directory.appendingPathComponent(name)) }
    let originals = try await scanner.registerImported(filenames: names)
    let parentID = originals[0].id!
    let child = try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO scoreLibrary VALUES(1, 'Parent', 0), (2, 'Child', 1);
            INSERT INTO library_score VALUES(1, ?);
            INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
                VALUES(?, 'Part', 1, 2, CURRENT_TIMESTAMP);
            UPDATE library_score SET libraryID = 2 WHERE itemID != ?;
            INSERT INTO setlist(id, title, createdAt) VALUES(1, 'Repeat', CURRENT_TIMESTAMP);
            INSERT INTO setlistItem(setlistID, scoreID, position)
                SELECT 1, id, 0 FROM score WHERE bookmarkID IS NOT NULL
                UNION ALL SELECT 1, id, 1 FROM score WHERE bookmarkID IS NOT NULL;
            """, arguments: [parentID, parentID, parentID])
        return try Score.filter(Column("bookmarkID") != nil).fetchOne(db)!
    }
    let childID = child.id!
    func retained(visible: Bool) async throws -> Score {
        try await queue.read { db in
            let entry = try Score.fetchOne(db, key: childID)!
            let members = try LibrarySnapshot.load(db).scores
            let occurrences = try Int64.fetchAll(db, sql: "SELECT scoreID FROM setlistItem ORDER BY position")
            let available = try Score.availableEntries.filter(Column("id") == childID).fetchCount(db)
            precondition(members == [1: [parentID], 2: [childID]])
            precondition(occurrences == [childID, childID] && (available == 1) == visible)
            precondition(entry.bookmarkID == child.bookmarkID && entry.documentRange == 1..<3)
            return entry
        }
    }

    var renamed = originals[0]
    renamed.title = "New"
    let updated = try await store.save([renamed], originals: [originals[0]])[0]
    let moved = try await retained(visible: true)
    precondition(moved.documentFilename == "New.pdf")
    let detached = directory.appendingPathComponent("Detached.tmp")
    try manager.moveItem(at: store.fileURL(for: updated), to: detached)
    try await scanner.rescan()
    _ = try await retained(visible: false)
    let returned = directory.appendingPathComponent("Returned.pdf")
    try manager.moveItem(at: detached, to: returned)
    try await scanner.rescan()
    let recovered = try await retained(visible: true)
    precondition(recovered.documentFilename == "Returned.pdf")

    try await store.moveToTrash(originals[1])
    let other = try await queue.read { db in try Score.fetchOne(db, key: originals[1].id!)! }
    do {
        try await store.deletePermanently([other, recovered])
        preconditionFailure("Recently Deleted accepted a live bookmark")
    } catch CocoaError.fileReadUnknown {}
    precondition(manager.fileExists(atPath: store.fileURL(for: other).path))
    _ = try await retained(visible: true)
    try await store.deletePermanently([other])

    let parent = try await queue.read { db in try Score.fetchOne(db, key: parentID)! }
    try await store.moveToTrash([parent, recovered])
    let hidden = try await retained(visible: false)
    let trashed = try await queue.read { db in try Score.fetchOne(db, key: parentID)! }
    do {
        try await store.restoreFromTrash(hidden)
        preconditionFailure("Restored an individual virtual entry")
    } catch CocoaError.fileReadUnknown {}
    try await store.restoreFromTrash(trashed)
    let restored = try await retained(visible: true)
    try await store.delete(restored)
    try await queue.read { db in
        let members = try LibrarySnapshot.load(db).scores
        let count = try Score.fetchCount(db)
        let occurrences = try Int.fetchOne(db, sql: "SELECT count(*) FROM setlistItem")
        let bookmarks = try Int.fetchOne(db, sql: "SELECT count(*) FROM pageBookmark")
        precondition(members == [1: [parentID]] && count == 1 && occurrences == 0 && bookmarks == 0)
        try db.checkForeignKeys()
    }
    let bytes = try Data(contentsOf: returned)
    precondition(bytes == Data(names[0].utf8))
    print("PASS: bookmark memberships and repeats survive rename, scan, mixed purge rejection and trash restore")
}

private func checkSidecar(_ db: Database, filename: String?, pages: [Int], end: Int? = nil) throws {
    let data = try LibrarySidecar.document(db)
    let catalog = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let scores = catalog["scores"] as! [String: [String: Any]]
    let lists = catalog["setlists"] as! [[String: Any]]
    let items = lists[0]["items"] as! [[String: Any]]
    guard let filename else {
        precondition(scores.isEmpty && items.isEmpty)
        return
    }
    precondition(scores.count == 1 && items[0]["file"] as? String == filename)
    let marks = scores[filename]!["bookmarks"] as! [[String: Any]]
    precondition(marks.map { $0["page"] as! Int } == pages)
    precondition(marks[0]["endPage"] as? Int == end)
    // The first bookmark occurs twice. Keep the range nested at both positions.
    let nested = items.dropFirst().map { $0["bookmark"] as! [String: Any] }
    precondition(nested.map { $0["page"] as! Int } == pages + [pages[0]])
    precondition(nested.allSatisfy { $0["file"] as? String == filename })
    precondition(nested[0]["endPage"] as? Int == end && nested.last?["endPage"] as? Int == end)
}
