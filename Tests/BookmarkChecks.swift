import Foundation
import GRDB

@MainActor
private func checkBookmarkMatchSelection(_ score: Score) {
    let draft = BookmarkDraft(score: score, pageCount: 4, page: 3)
    draft.title = "Test"
    draft.selectItem(true)
    for page in [1, 1, 0] {
        draft.fromText = "2"
        draft.endField = "4"
        draft.selectPage(page)
        precondition(draft.startPage == page && draft.endPage == page && draft.previewPage == page)
    }
    draft.selectItem(false)
    draft.selectPage(2)
    precondition(!draft.isItem && draft.startPage == 2 && draft.endPage == nil && draft.previewPage == 2)
    draft.selectItem(true)
    draft.selectPage(-1)
    draft.selectPage(4)
    precondition(draft.fromText == "3" && draft.toText == "3" && draft.previewPage == 2)
    precondition(draft.title == "Test" && draft.isValid && draft.existing == nil)
}

@MainActor
func checkBookmarkSaves() async throws {
    try await checkOutlineImport()
    let score = Score(id: 1, filename: "Draft.pdf", title: "Draft", pageCount: 5, addedAt: .now,
                      lastPage: 0, sha256: "draft", fileSize: 1, modifiedAt: .now)
    let document = AnnotationDocument(scoreID: 1, sha256: score.sha256, addedAt: score.addedAt)
    let db = try await bookmarkDatabase(for: document)
    let store = CollectionsStore(dbQueue: db)
    func saved() async throws -> [PageBookmark] {
        try await db.read { try PageBookmark.order(Column("id")).fetchAll($0) }
    }

    func submit(_ draft: BookmarkDraft, another: Bool, failing: Bool) async throws {
        let before = try await saved()
        let title = draft.title, start = draft.fromText, end = draft.toText
        if failing {
            let event = draft.existing == nil ? "INSERT" : "UPDATE"
            try await db.write { db in
                try db.execute(sql: """
                    CREATE TEMP TRIGGER rejectBookmark BEFORE \(event) ON pageBookmark
                    BEGIN SELECT RAISE(ABORT, 'reject bookmark'); END
                    """)
            }
        }
        var completions = 0
        guard let task = draft.save(in: store, addAnother: another, onSuccess: { completions += 1 })
        else { preconditionFailure("Valid submission was ignored") }
        precondition(draft.isSaving)
        let duplicate = draft.save(in: store, addAnother: false) { preconditionFailure("Duplicate completion") }
        precondition(duplicate == nil)
        await task.value
        precondition(!draft.isSaving)
        if failing {
            try await db.write { try $0.execute(sql: "DROP TRIGGER rejectBookmark") }
            let after = try await saved()
            precondition(before == after && completions == 0 && draft.saveError != nil)
            precondition(draft.title == title && draft.fromText == start && draft.toText == end)
            draft.saveError = nil
        } else {
            precondition(completions == 1 && draft.saveError == nil)
        }
    }

    checkBookmarkMatchSelection(score)
    let draft = BookmarkDraft(score: score, pageCount: 5, page: 1)
    // fsJUBookFromPage → FromToPage → PageState → AgainItem.
    draft.title = "  Cue  "
    draft.selectItem(true)
    draft.endField = "23"
    draft.selectItem(false)
    precondition(draft.issue?.message == "Page numbers cannot be greater than the file’s page count.")
    precondition(draft.toText == nil && draft.endPage == nil)
    for another in [true, false] {
        let rejected = draft.save(in: store, addAnother: another) { preconditionFailure("Invalid range saved") }
        precondition(rejected == nil && !draft.isSaving)
    }
    draft.selectItem(true)
    precondition(draft.endField == "23")
    draft.endField = "2"
    draft.selectItem(false)
    draft.fromText = "3"
    precondition(draft.isValid && draft.endPage == nil)
    draft.selectItem(true)
    precondition(draft.endField == "2" && !draft.isValid && draft.previewPage == 1)
    draft.fromText = "2"
    draft.endField = "3"
    draft.selectItem(false)
    draft.endField = "5" // stale edit from the hidden field
    draft.selectItem(true)
    precondition(draft.endField == "3" && draft.isValid)
    draft.preview(4)
    draft.preview(5)
    precondition(draft.startPage == 1 && draft.endPage == 2 && draft.previewPage == 4)
    try await submit(draft, another: true, failing: true)
    try await submit(draft, another: true, failing: false)
    let first = try await saved()
    precondition(first.count == 1 && first[0].title == "Cue" && first[0].startPage == 1 && first[0].endPage == 2)
    precondition(draft.title.isEmpty && draft.startPage == 3 && draft.endPage == 3 && draft.previewPage == 3)
    draft.title = "Page"
    draft.selectItem(false)
    try await submit(draft, another: false, failing: true)
    try await submit(draft, another: false, failing: false)
    let second = try await saved()
    precondition(second.count == 2 && second[0] == first[0] && second[1].title == "Page" && !second[1].isItem)

    let conversion = BookmarkDraft(score: score, pageCount: 5, bookmark: second[1])
    precondition(!conversion.isItem && conversion.isValid)
    conversion.selectItem(true)
    precondition(conversion.isItem && conversion.toText == "" && !conversion.isValid)
    precondition(conversion.issue?.message == "“From” and “To” fields can only contain positive numbers.")
    for invalid in ["", "0", "-1", "x", "6", String(Int.max), "1"] {
        conversion.endField = invalid
        precondition(!conversion.isValid && conversion.toText == invalid)
        let rejected = conversion.save(in: store, addAnother: false) { preconditionFailure("Invalid save") }
        precondition(rejected == nil && !conversion.isSaving)
    }
    precondition(conversion.issue?.message == "The last page is less than the first page.")
    precondition(conversion.issue?.from == true && conversion.issue?.to == true)
    conversion.endField = "6"
    precondition(conversion.issue?.message == "Page numbers cannot be greater than the file’s page count.")
    precondition(conversion.issue?.from == false && conversion.issue?.to == true)
    conversion.endField = "4"
    precondition(conversion.isValid && conversion.startPage == 3 && conversion.endPage == 3)
    conversion.fromText = ""
    precondition(!conversion.isValid && conversion.previewPage == 3)
    conversion.fromText = "2"
    precondition(conversion.isValid && conversion.previewPage == 3)
    conversion.selectItem(false)
    precondition(conversion.isValid && !conversion.isItem && conversion.endPage == nil)
    // UIKit can finish editing To after a tap has already selected Page.
    precondition(conversion.endField.isEmpty)
    conversion.endField = "4"
    precondition(!conversion.isItem && conversion.toText == nil && conversion.isValid)
    conversion.fromText = "0"
    precondition(!conversion.isValid && conversion.previewPage == 3)
    precondition(conversion.issue?.message == "A “from” page number is required.")
    conversion.selectPage(2)
    precondition(conversion.isValid && conversion.fromText == "3" && conversion.previewPage == 2)
    let unchanged = try await saved()
    precondition(unchanged == second)

    let edit = BookmarkDraft(score: score, pageCount: 5, bookmark: first[0])
    edit.title = "Coda"
    edit.fromText = "4"
    edit.endField = "5"
    // Keep the bookmark row intact and the same physical ID. Only the PDF changes.
    let add = BookmarkDraft(score: score, pageCount: 5, page: 4)
    add.selectItem(false)
    add.title = "Last"
    for change in ["sha256 = 'replacement'", "addedAt = '2000-01-01 00:00:00.000'", "pageCount = 4"] {
        try await db.write { try $0.execute(sql: "UPDATE score SET \(change)") }
        for pending in [add, edit] {
            let original = pending.existing, end = pending.endPage
            guard let task = pending.save(in: store, addAnother: true, onSuccess: {
                preconditionFailure("Saved a draft into a different or shortened PDF")
            }) else { preconditionFailure("Expected a valid draft before commit") }
            await task.value
            let rows = try await saved()
            precondition(rows == second && pending.saveError != nil && !pending.isSaving)
            precondition(pending.existing == original && pending.endPage == end)
        }
        try await db.write { db in
            try db.execute(sql: "UPDATE score SET sha256 = ?, addedAt = ?, pageCount = 5",
                           arguments: [document.sha256, document.addedAt])
        }
    }
    print("PASS: retained Page adds and Item edits reject replaced and shortened PDFs")
    try await submit(edit, another: false, failing: true)
    try await submit(edit, another: false, failing: false)
    let updated = try await saved()
    precondition(updated.count == 2 && updated[0].id == first[0].id && updated[1] == second[1])
    precondition(updated[0].title == "Coda" && updated[0].startPage == 3 && updated[0].endPage == 4)
    conversion.selectItem(true)
    conversion.endField = "5"
    try await submit(conversion, another: false, failing: true)
    try await submit(conversion, another: false, failing: false)
    let converted = try await saved()
    precondition(converted.count == 2 && converted[0] == updated[0] && converted[1].id == second[1].id)
    let restored = BookmarkDraft(score: score, pageCount: 5, bookmark: converted[1])
    precondition(restored.isItem && restored.isValid && restored.fromText == "3" && restored.toText == "5")
    let plus = BookmarkDraft(score: score, pageCount: 5, bookmark: converted[1])
    plus.selectItem(false)
    plus.title = "Updated page"
    try await submit(plus, another: true, failing: true)
    precondition(plus.existing == converted[1])
    try await submit(plus, another: true, failing: false)
    let renamed = try await saved()
    precondition(renamed.count == 2 && renamed[1].id == second[1].id && renamed[1].title == "Updated page")
    precondition(plus.existing == nil && plus.title.isEmpty && plus.fromText == "1" && !plus.isItem)
    plus.title = "Another page"
    try await submit(plus, another: false, failing: false)
    let result = try await saved()
    precondition(result.count == 3 && Array(result.prefix(2)) == renamed && result[2].title == "Another page")

    // The chapter ends at 4. Switching to Page and typing 3 leaves To hidden.
    let sequence = BookmarkDraft(score: score, pageCount: 5, page: 0)
    sequence.selectItem(true)
    sequence.endField = "4"
    sequence.selectItem(false)
    sequence.fromText = "3"
    sequence.title = "Across"
    try await submit(sequence, another: true, failing: false)
    let page = try await saved().last!
    precondition(page.startPage == 2 && !page.isItem)
    precondition(sequence.fromText == "5" && sequence.previewPage == 4 && !sequence.isItem)

    let change = BookmarkDraft(score: score, pageCount: 5, bookmark: page)
    change.selectItem(true)
    change.endField = "3"
    try await submit(change, another: true, failing: false)
    precondition(change.fromText == "4" && change.toText == "4" && change.previewPage == 3)
    precondition(BookmarkDraft(score: score, pageCount: 5, page: 0).isItem)
    change.title = "Last"
    change.endField = "5"
    try await submit(change, another: true, failing: false)
    precondition(change.fromText == "6" && change.toText == "6" && change.previewPage == 4)
    change.title = "After the end"
    precondition(!change.isValid && change.issue?.from == true && change.issue?.to == false)
    precondition(change.save(in: store, addAnother: true) { preconditionFailure() } == nil)
    print("PASS: bookmark + uses the retained end and blocks out-of-range suggestions")
    print("PASS: bookmark field validation, preview bounds and persisted Page to Item conversion")
    print("PASS: bookmark Save, + and Edit retain failed drafts, reject duplicate taps and retry once")
}

private func bookmarkDatabase(for document: AnnotationDocument) async throws -> DatabaseQueue {
    let db = try DatabaseQueue()
    try await db.write { db in
        try db.execute(sql: """
            CREATE TABLE activeLibrary(singleton INTEGER PRIMARY KEY, libraryID INTEGER NOT NULL);
            CREATE TABLE score(id INTEGER PRIMARY KEY, sha256 TEXT, addedAt DATETIME, pageCount INTEGER,
                               bookmarkID INTEGER, deletedAt DATETIME, missingFilename TEXT);
            INSERT INTO score(id, sha256, addedAt, pageCount) VALUES (?, ?, ?, 5)
            """, arguments: [document.scoreID, document.sha256, document.addedAt])
    }
    var migrator = DatabaseMigrator()
    CollectionsMigrations.register(in: &migrator)
    try migrator.migrate(db)
    try await db.write(installBookmarkEntryFixture)
    return db
}

// Stand in for the derived row in the focused collection database. The
// full storage checks cover inheritance and synchronization by real triggers.
func installBookmarkEntryFixture(_ db: Database) throws {
    try db.execute(sql: """
        ALTER TABLE score ADD COLUMN parentScoreID INTEGER;
        ALTER TABLE score ADD COLUMN reference TEXT;
        ALTER TABLE score ADD COLUMN rating INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE score ADD COLUMN difficulty INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE score ADD COLUMN durationSeconds INTEGER;
        ALTER TABLE score ADD COLUMN tempo INTEGER;
        ALTER TABLE score ADD COLUMN musicalKey TEXT;
        CREATE TRIGGER bookmark_entry_fixture AFTER INSERT ON pageBookmark
        BEGIN
            INSERT INTO score(bookmarkID, parentScoreID, pageCount)
            VALUES(NEW.id, NEW.scoreID, coalesce(NEW.endPage, NEW.startPage) - NEW.startPage + 1);
        END;
        """)
}

private func checkOutlineImport() async throws {
    let document = AnnotationDocument(scoreID: 1, sha256: "original", addedAt: Date(timeIntervalSince1970: 123.456789))
    let db = try await bookmarkDatabase(for: document)
    let store = CollectionsStore(dbQueue: db)
    func saved() async throws -> [PageBookmark] {
        try await db.read { try PageBookmark.order(Column("id")).fetchAll($0) }
    }

    let outline = [("First", 0), ("Last", 4), ("Another heading", 4)]
    let item = BookmarkIndexEntry(title: "Section", start: 1, end: 2)
    let page = BookmarkIndexEntry(title: "Here", start: 3, end: nil)
    try await store.importBookmarks([], for: document)
    try await store.importBookmarkRanges([], for: document)
    for (start, end) in [(-1, nil), (0, -1), (2, 1), (1, 5), (Int.max, Int.max)] as [(Int, Int?)] {
        do {
            let bad = BookmarkIndexEntry(title: "Invalid", start: start, end: end)
            try await store.importBookmarkRanges([item, bad], for: document)
            preconditionFailure("Imported an invalid index range")
        } catch CollectionsStore.BookmarkError.invalidRange {}
    }
    for title in ["", " \t\n", "truncated\0title"] {
        do {
            try await store.importBookmarkRanges([item, .init(title: title, start: 0, end: nil)], for: document)
            preconditionFailure("Imported an invalid index title")
        } catch CollectionsStore.BookmarkError.invalidTitle {}
    }
    do {
        var tagged = page
        tagged.tags = "Test"
        try await store.importBookmarkRanges([item, tagged], for: document)
        preconditionFailure("Silently discarded metadata")
    } catch CollectionsStore.BookmarkError.unsupportedMetadata {}
    do {
        try await store.importBookmarks([outline[0], ("Invalid", 5)], for: document)
        preconditionFailure("Imported a page outside the parent PDF")
    } catch CollectionsStore.BookmarkError.invalidRange {}
    let empty = try await saved()
    precondition(empty.isEmpty)

    for change in ["sha256 = 'replacement'", "addedAt = '2000-01-01 00:00:00.000'",
                   "deletedAt = CURRENT_TIMESTAMP", "missingFilename = 'Gone.pdf'", "bookmarkID = 1"] {
        try await db.write { db in
            try db.execute(sql: "UPDATE score SET sha256 = 'original', addedAt = ?, bookmarkID = NULL, deletedAt = NULL, missingFilename = NULL",
                           arguments: [document.addedAt])
            try db.execute(sql: "UPDATE score SET \(change)")
        }
        do {
            try await store.importBookmarkRanges([item, page], for: document)
            preconditionFailure("Imported into another revision or an unavailable parent")
        } catch CollectionsStore.BookmarkError.stale {}
          catch ReaderStorage.Conflict.score {}
    }
    try await db.write { db in
        try db.execute(sql: """
            UPDATE score SET bookmarkID = NULL;
            CREATE TEMP TRIGGER rejectSecond BEFORE INSERT ON pageBookmark WHEN NEW.title = 'Last'
            BEGIN SELECT RAISE(ABORT, 'reject bookmark'); END
            """)
    }
    do {
        try await store.importBookmarks(outline, for: document)
        preconditionFailure("Ignored a failing second insert")
    } catch is DatabaseError {}
    let failed = try await saved()
    precondition(failed.isEmpty)
    try await db.write { try $0.execute(sql: "DROP TRIGGER rejectSecond") }
    try await store.importBookmarks(outline, for: document)
    let rows = try await saved()
    precondition(rows.map(\.title) == outline.map { $0.0 } && rows.map(\.startPage) == [0, 4, 4])
    precondition(rows.allSatisfy { !$0.isItem && $0.scoreID == document.scoreID })
    try await store.importBookmarkRanges([item, page, .init(title: "Last", start: 4, end: 4)], for: document)
    let imported = try await saved()
    precondition(Array(imported.prefix(rows.count)) == rows)
    let added = Array(imported.dropFirst(rows.count))
    precondition(added.map(\.title) == ["Section", "Here", "Last"])
    precondition(added.map(\.startPage) == [1, 3, 4] && added.map(\.endPage) == [2, nil, 4])
    precondition(added.map(\.isItem) == [true, false, true] && added.allSatisfy { $0.scoreID == 1 })
    print("PASS: atomic outline and index imports, mixed Pages and Items, rollback and physical parent revision")
}
