import Foundation
import GRDB

// SortKey otherwise pulls the full SwiftUI settings hierarchy into the host build.
enum SettingsKeys { static let ignoreArticles = "setting.sortIgnoringArticles" }

private extension ScoreScanner {
    // The release runs on this actor only after registerImported has suspended on the active scan.
    func registerDuringScan(release: AsyncStream<Void>.Continuation) async throws -> [Score] {
        Task { self.resumeInspection(release) }
        return try await registerImported(filenames: ["Late.pdf", "Paused.pdf"])
    }

    func resumeInspection(_ release: AsyncStream<Void>.Continuation) { release.finish() }
}

private func checkRescans() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let queue = try DatabaseQueue()
    let migration = AppDatabase.migrator
    try migration.migrate(queue, upTo: "separate-pdf-annotations")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt, legacyPDFLength)
            VALUES (1, 'A.pdf', 'Edited title', CURRENT_TIMESTAMP, 'original', 8, CURRENT_TIMESTAMP, 4);
            INSERT INTO annotationLayer(id, scoreID, page, name, createdAt) VALUES (1, 1, 0, 'Imported', CURRENT_TIMESTAMP);
            INSERT INTO forScoreImportedLayer VALUES (1);
            INSERT INTO annotationLayer(id, scoreID, page, name, isVisible, createdAt)
                VALUES (2, 1, NULL, 'My layer', 0, CURRENT_TIMESTAMP);
            INSERT INTO annotationDrawing VALUES (2, 0, X'1234');
            INSERT INTO annotationImage VALUES (1, 0, X'ABCD');
            INSERT INTO annotationMark(layerID, page, kind, content, x, y, size, colour)
                VALUES (1, 0, 'text', 'Keep', 1, 2, 3, 'black');
            INSERT INTO pageBookmark(scoreID, title, startPage, createdAt) VALUES (1, 'Bookmark', 0, CURRENT_TIMESTAMP);
            INSERT INTO setlist(id, title, createdAt) VALUES (1, 'Concert', CURRENT_TIMESTAMP);
            INSERT INTO setlistItem(setlistID, scoreID, position) VALUES (1, 1, 0);
            """)
    }
    try migration.migrate(queue)
    let annotations = AnnotationStore(dbQueue: queue)
    let baseline = try annotations.loadCurrent(scoreID: 1)
    precondition(baseline.marks.count == 1 && baseline.drawings.count == 1 && baseline.images.count == 1)

    func file(_ name: String) -> URL { directory.appendingPathComponent(name + ".pdf") }
    func put(_ name: String, _ bytes: String) throws { try Data(bytes.utf8).write(to: file(name), options: .atomic) }
    func remove(_ name: String) throws { try FileManager.default.removeItem(at: file(name)) }
    func visible() throws -> [String: Int64] {
        try queue.read { db in
            Dictionary(uniqueKeysWithValues: try Score.available.fetchAll(db).map { ($0.filename, $0.id!) })
        }
    }
    func verifyState() throws {
        let after = try annotations.loadCurrent(scoreID: 1)
        precondition(baseline == after)
        try queue.read { db in
            let row = try Score.fetchOne(db, key: 1)!
            precondition(row.title == "Edited title" && row.legacyPDFLength == 4 && row.deletedAt == nil)
            let kept = try Int.fetchOne(db, sql: """
                SELECT count(*) FROM setlistItem JOIN pageBookmark USING (scoreID)
                JOIN annotationLayer USING (scoreID) JOIN forScoreImportedLayer ON layerID = annotationLayer.id
                WHERE scoreID = 1
                """)
            precondition(kept == 1)
        }
    }

    // Exercise real directory enumeration, batching, matching, migrations and GRDB writes.
    // Tiny file contents stand in for the PDF digest and document metadata.
    let (stream, started) = AsyncStream<Void>.makeStream()
    let (gate, release) = AsyncStream<Void>.makeStream()
    let scanner = ScoreScanner(dbQueue: queue, documentsURL: directory) { input in
        let content = try String(contentsOf: input.url, encoding: .utf8)
        if content == "unreadable" { throw CocoaError(.fileReadCorruptFile) }
        if content == "another alteration in place" {
            try await queue.write { db in
                try db.execute(sql: "UPDATE score SET title = 'Changed during scan', lastPage = 1 WHERE filename = 'Renamed.pdf'")
            }
        }
        if input.name == "Paused.pdf" {
            started.yield()
            for await _ in gate { break }
        }
        return ScannedFile(file: input, sha256: content, pageCount: 2, firstPageNumber: nil,
                           title: input.name, composer: nil)
    }
    try await scanner.rescan()
    try await scanner.rescan()
    var ids = try visible()
    precondition(ids.isEmpty)
    try verifyState()
    do {
        _ = try await scanner.registerImported(filenames: ["A.pdf"])
        preconditionFailure("A missing score cannot be registered")
    } catch CocoaError.fileReadNoSuchFile {}
    try put("A", "original")
    try await scanner.rescan()
    ids = try visible()
    precondition(ids == ["A.pdf": 1])
    try verifyState()
    // An atomic save can reuse both size and mtime without an intervening
    // rescan. A different file must never adopt the old drawing or setlist.
    let mtime = try DiskFile(url: file("A")).modified
    try put("A", "stranger")
    try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: file("A").path)
    try await scanner.rescan()
    let impostor = try visible()["A.pdf"]!
    precondition(impostor != 1)
    let clean = try annotations.loadCurrent(scoreID: impostor)
    precondition(clean.marks.isEmpty && clean.drawings.isEmpty && clean.images.isEmpty)
    try verifyState()
    try put("A", "original")
    try await scanner.rescan()
    ids = try visible()
    precondition(ids == ["A.pdf": 1])
    try verifyState()
    print("PASS: active replacement with matching size and mtime leaves old graph hidden and recoverable")

    try FileManager.default.moveItem(at: file("A"), to: file("Renamed"))
    try await scanner.rescan()
    ids = try visible()
    precondition(ids == ["Renamed.pdf": 1])
    let editing = try await queue.read { try Score.fetchOne($0, key: 1)! }
    try remove("Renamed")
    try await scanner.rescan()
    var edited = editing
    edited.rating = 4
    let store = ScoreStore(dbQueue: queue, documentsURL: directory)
    try await store.save([edited], originals: [editing])
    try await queue.read { db in
        let hidden = try Score.fetchOne(db, key: 1)!
        precondition(hidden.rating == 4 && hidden.missingFilename == "Renamed.pdf")
    }
    try put("Renamed", "replaced")
    try await scanner.rescan()
    ids = try visible()
    let replacement = ids["Renamed.pdf"]!
    precondition(replacement != 1)
    let prior = try await queue.read { try Score.fetchOne($0, key: replacement)! }
    try put("Renamed", "original")
    try FileManager.default.setAttributes([.modificationDate: prior.modifiedAt], ofItemAtPath: file("Renamed").path)
    try await scanner.rescan()
    ids = try visible()
    precondition(ids["Renamed.pdf"] == 1)
    try put("Renamed", "unreadable")
    try await scanner.rescan()
    ids = try visible()
    precondition(ids.isEmpty)
    try put("Renamed", "replaced")
    try await scanner.rescan()
    ids = try visible()
    precondition(ids["Renamed.pdf"] == replacement)
    try verifyState()
    print("PASS: migration, temporary absence, rename, unreadable and same-name replacements, native state")

    try put("Edit", "initial")
    try await scanner.rescan()
    let edit = try visible()["Edit.pdf"]!
    try await queue.write { db in
        try db.execute(sql: "INSERT INTO annotationLayer(scoreID, page, name, createdAt) VALUES (?, 0, 'Edit', CURRENT_TIMESTAMP)",
                       arguments: [edit])
    }
    let beforeEdit = try DiskFile(url: file("Edit"))
    try Data("revised".utf8).write(to: file("Edit"))
    try FileManager.default.setAttributes([.modificationDate: beforeEdit.modified], ofItemAtPath: file("Edit").path)
    try await scanner.rescan()
    let revised = try await queue.read { try Score.available.filter(Column("filename") == "Edit.pdf").fetchOne($0)! }
    precondition(revised.id == edit && revised.sha256 == "revised")
    let retained = try annotations.loadCurrent(scoreID: edit)
    precondition(retained.layers.contains { $0.name == "Edit" })
    // A migrated row with no physical identity cannot claim an unverified replacement.
    try await queue.write { db in try db.execute(sql: "UPDATE score SET fileIdentity = NULL WHERE id = ?", arguments: [edit]) }
    try put("Edit", "unknown")
    try await scanner.rescan()
    let deferred = try visible()["Edit.pdf"]
    precondition(deferred != edit)
    print("PASS: same-inode edit keeps graph while an ambiguous changed file after migration is isolated")

    try put("Copy1", "identical")
    try put("Copy2", "identical")
    try put("Solo", "unique")
    try await scanner.rescan()
    let before = try visible()
    for name in ["Copy1", "Copy2", "Solo"] { try remove(name) }
    try await scanner.rescan()
    for i in 0..<29 { try put("Batch-\(i)", "unique-\(i)") }
    try put("NewCopy", "identical")
    try put("NewSolo1", "unique")
    try put("NewSolo2", "unique")
    try await scanner.rescan()
    ids = try visible()
    for name in ["Copy1.pdf", "Copy2.pdf", "Solo.pdf"] { precondition(!ids.values.contains(before[name]!)) }
    try put("Copy2", "identical")
    try put("Copy1", "identical")
    try put("Solo", "unique")
    try await scanner.rescan()
    ids = try visible()
    for name in ["Copy1.pdf", "Copy2.pdf", "Solo.pdf"] { precondition(ids[name] == before[name]) }
    print("PASS: ambiguous renames in both directions across batches, exact duplicate restoration")

    let displaced = ids["Batch-0.pdf"]!
    try remove("Batch-0")
    try put("Paused", "unique-0")
    let running = Task {
        defer { started.finish() }
        try await scanner.rescan()
    }
    // A scan that exits before inspection must surface its error instead of stranding the waiter.
    var inspection = stream.makeAsyncIterator()
    guard await inspection.next() != nil else {
        release.finish()
        try await running.value
        preconditionFailure("Scan skipped Paused.pdf")
    }
    defer { release.finish() }
    try put("Late", "unique-0")
    let imported = try await scanner.registerDuringScan(release: release)
    try await running.value
    precondition(imported.map(\.filename) == ["Late.pdf", "Paused.pdf"])
    precondition(!imported.contains { $0.id == displaced })
    // Atomic writes replace the inode. This fixture actually edits in place.
    try Data("another alteration in place".utf8).write(to: file("Renamed"))
    try await scanner.rescan()
    let updated = try await queue.read { try Score.fetchOne($0, key: replacement)! }
    precondition(updated.title == "Changed during scan" && updated.lastPage == 1)
    print("PASS: concurrent import, import order and metadata preservation")
}

try await checkBookmarkStorage()
try await checkBackups()
try await checkRescans()
try await checkDropboxRescans()
try await checkScoreCopies()
try await checkCropRecovery()
try await checkReflowStorage()
try await checkMIDIStorage()
try await checkScoreNotes()
try await checkScoreLibraries()
try await checkScoreTracks()
try await checkAudioFiles()
try await checkPageSavers()
try await checkRearrangements()
try await checkTrash()
try await checkLibraryLinks()
try checkImportLayers()
try await checkShareStorage()
try await checkScoreImport()
try await checkLibraryAccess()

try await checkTitleRenames()

private func checkTitleRenames() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("Documents")
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    func path(_ name: String) -> URL { folder.appendingPathComponent(name) }
    func openDatabase(replacing old: DatabaseQueue? = nil) throws -> DatabaseQueue {
        try old?.close()
        let queue = try DatabaseQueue(path: root.appendingPathComponent("library.sqlite").path)
        try AppDatabase.migrator.migrate(queue)
        return queue
    }
    let queue = try openDatabase()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let bytes = fixturePDF("Source", pages: 3), occupied = fixturePDF("Other", pages: 1)
    try bytes.write(to: path("Music.pdf"))
    try occupied.write(to: path("J.pdf"))
    try await store.rescan()
    let original = try await queue.write { db in
        try db.execute(sql: """
            UPDATE score SET title = 'Music', pageCount = 3, lastPage = 2, tags = 'Practice',
              dropboxAccountID = 'account', dropboxFileID = 'origin', dropboxRev = '1' WHERE filename = 'Music.pdf';
            INSERT INTO annotationLayer(scoreID, name, createdAt)
                SELECT id, 'Original', CURRENT_TIMESTAMP FROM score WHERE filename = 'Music.pdf';
            INSERT INTO annotationDrawing(layerID, page, data) SELECT id, 1, X'ABCD' FROM annotationLayer;
            INSERT INTO pageBookmark(scoreID, title, startPage, endPage, createdAt)
                SELECT id, 'Excerpt', 0, 1, CURRENT_TIMESTAMP FROM score WHERE filename = 'Music.pdf';
            INSERT INTO setlist(id, title, createdAt) VALUES (1, 'Program', CURRENT_TIMESTAMP);
            INSERT INTO setlistItem(setlistID, scoreID, position)
                SELECT 1, id, 0 FROM score WHERE filename = 'Music.pdf';
            INSERT INTO setlistItem(setlistID, scoreID, position)
                SELECT 1, id, 1 FROM score WHERE bookmarkID IS NOT NULL;
            """)
        return try Score.filter(Column("filename") == "Music.pdf").fetchOne(db)!
    }
    func save(_ score: Score, title: String, rename: Bool = true) async throws -> Score {
        var edited = score
        edited.title = title
        return try await store.save([edited], originals: [score], renamePDFs: rename)[0]
    }
    let annotations = AnnotationStore(dbQueue: queue)
    let baseline = try annotations.loadCurrent(scoreID: original.id!)
    let unchanged = try await save(original, title: "Different", rename: false)
    var rating = unchanged
    rating.rating = 4
    let rated = try await store.save([rating], originals: [unchanged])[0]
    precondition(rated.filename == original.filename && rated.title == "Different" && rated.rating == 4)
    let embedded = try await save(rated, title: "Embedded")
    precondition(embedded.filename == "Embedded.pdf" && !manager.fileExists(atPath: path("Music.pdf").path))
    let lower = try await save(embedded, title: "embedded")
    precondition(lower.filename == "embedded.pdf")
    let numbered = try await save(lower, title: "J")
    let oldBytes = try Data(contentsOf: path("J.pdf"))
    let newBytes = try Data(contentsOf: path("J 2.pdf"))
    precondition(numbered.filename == "J 2.pdf" && numbered.title == "J" && oldBytes == occupied && newBytes == bytes)
    let mismatch = try await save(numbered, title: "Mismatch", rename: false)
    let repeated = try await save(mismatch, title: "J")
    precondition(repeated.filename == numbered.filename)
    let punctuation = try await save(repeated, title: "E: 12?!.pdf")
    precondition(punctuation.filename == "E: 12?!.pdf.pdf")
    try await store.rescan()
    let linked = try await store.currentDropboxScore(punctuation)
    let stale = try await store.currentDropboxScore(original)
    let now = try annotations.loadCurrent(scoreID: original.id!)
    precondition(stale == nil && linked?.id == original.id && linked?.dropboxFileID == "origin")
    precondition(linked?.lastPage == 2 && linked?.tags == "Practice" && now == baseline && !now.drawings.isEmpty)
    // Restart from disk, then reuse the vacated filename for an identical
    // copy. Neither the native drawing nor the catalog links may follow it.
    let before = try await queue.read { try LibrarySidecar.document($0) }
    let reopened = try openDatabase(replacing: queue)
    let fresh = ScoreStore(dbQueue: reopened, documentsURL: folder)
    try await fresh.rescan()
    let after = try await reopened.read { try LibrarySidecar.document($0) }
    precondition(before == after)
    try bytes.write(to: path(original.filename))
    let copy = try await fresh.registerImported(filenames: [original.filename])[0]
    precondition(copy.id != original.id && copy.sha256 == original.sha256)
    let marks = AnnotationStore(dbQueue: reopened)
    let kept = try marks.loadCurrent(scoreID: original.id!)
    let clean = try marks.loadCurrent(scoreID: copy.id!)
    precondition(kept == baseline && clean.layers.isEmpty)
    try await reopened.read { db in
        let catalog = try JSONSerialization.jsonObject(with: LibrarySidecar.document(db)) as! [String: Any]
        let scores = catalog["scores"] as! [String: [String: Any]]
        let entries = catalog["setlists"] as! [[String: Any]]
        let items = entries[0]["items"] as! [[String: Any]]
        let nested = items[1]["bookmark"] as! [String: Any]
        precondition(scores[punctuation.filename]?["title"] as? String == punctuation.title)
        precondition(scores[punctuation.filename]?["bookmarks"] != nil)
        precondition(scores[copy.filename] != nil && scores[copy.filename]?["bookmarks"] == nil)
        precondition(items[0]["file"] as? String == punctuation.filename)
        precondition(nested["file"] as? String == punctuation.filename && nested["title"] as? String == "Excerpt")
        try db.checkForeignKeys()
    }
    try await checkRenameRejection(fresh, current: punctuation, stale: original)
    print("PASS: reopened title rename keeps catalog paths and drawings off a same-byte copy at the old name")
    print("PASS: title rename opt-out, suffixes, case, punctuation, local state, Dropbox identity and rollback")
}

private func checkRenameRejection(_ store: ScoreStore, current: Score, stale: Score) async throws {
    let queue = store.dbQueue, manager = FileManager.default
    let url = store.fileURL(for: current)
    let bytes = try Data(contentsOf: url)
    func reject(_ selection: [Score]) async throws {
        let names = try manager.contentsOfDirectory(atPath: store.documentsURL.path).sorted()
        let edits = selection.map { original in
            var edited = original
            edited.title = "Renamed"
            edited.tags = "Should roll back"
            return edited
        }
        let result = try? await store.save(edits, originals: selection)
        let after = try manager.contentsOfDirectory(atPath: store.documentsURL.path).sorted()
        let saved = try await queue.read { db in try Score.fetchOne(db, key: current.id!) }
        precondition(result == nil && names == after && saved == current)
    }
    try await reject([stale])
    try Data("Replaced".utf8).write(to: url)
    try await reject([current])
    try bytes.write(to: url)
    let other = try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE rejectRename(id INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER failRename AFTER UPDATE OF filename ON score
                BEGIN INSERT INTO rejectRename VALUES (-1); END;
            """)
        return try Score.filter(Column("filename") == "J.pdf").fetchOne(db)!
    }
    try await reject([current, other])
    let restored = try Data(contentsOf: url)
    precondition(restored == bytes)
}

try await checkAutomaticFetch()

private func checkAutomaticFetch() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    // Supply only the PDFKit boundary; title selection, defaults and
    // reconciliation all use the production scanner.
    @Sendable func inspect(_ file: DiskFile, fetch: Bool) throws -> ScannedFile {
        try ScannedFile(file: file, sha256: FileHash.sha256(of: file.url), pageCount: 3,
                        firstPageNumber: 5, automaticFetch: fetch) {
            precondition(fetch, "Disabled scan read embedded properties")
            return ("Embedded title", "QA Author", "QA Genre", "QA Tag, Second")
        }
    }
    func scanner(fetch: Bool) -> ScoreScanner {
        ScoreScanner(dbQueue: queue, documentsURL: folder) { try inspect($0, fetch: fetch) }
    }
    let music = folder.appendingPathComponent("Music.PDF")
    try fixturePDF("Music", pages: 3).write(to: music)
    let disabled = try await scanner(fetch: false).registerImported(filenames: ["Music.PDF"])[0]
    precondition(disabled.title == "Music" && disabled.composer == nil && disabled.genres == nil && disabled.tags == nil)
    let enabled = scanner(fetch: true)
    let next = folder.appendingPathComponent("New.Music.pdf")
    try fixturePDF("New", pages: 3).write(to: next)
    let imported = try await enabled.registerImported(filenames: ["Music.PDF", "New.Music.pdf"])
    let score = imported[1]
    precondition(imported[0] == disabled && score.id != disabled.id)
    precondition(score.title == "New.Music" && score.composer == "QA Author")
    precondition(score.genres == "QA Genre" && score.tags == "QA Tag, Second" && score.firstPageNumber == 5)

    // The archive importer uses the same scan to stage a PDF but supplies its own fields.
    var shared = try Score(inspect(DiskFile(url: next), fetch: true))
    ForScoreMetadata(composer: "Shared").apply(to: &shared)
    precondition(shared.composer == "Shared" && shared.genres == nil && shared.tags == nil)

    var edited = score
    edited.title = "My title"
    edited.composer = nil
    edited.tags = "My tags"
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let saved = try await store.save([edited], originals: [score], renamePDFs: false)[0]
    let moved = folder.appendingPathComponent("Moved.pdf")
    try files.moveItem(at: next, to: moved)
    let restored = try await enabled.registerImported(filenames: ["Moved.pdf"])[0]
    precondition(restored.id == saved.id && restored.title == saved.title && restored.composer == nil && restored.tags == saved.tags)
    print("PASS: automatic PDF metadata on first discovery only, filename title and retained local edits")
}

try await checkConcurrentMetadata()

private func checkConcurrentMetadata() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let names = ["Renamed.pdf", "Other.pdf"]
    for name in names { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
    let scores = try await store.registerImported(filenames: names)
    var initial = scores[0]
    initial.title = "Saved"
    let draft = try await store.save([initial], originals: scores, renamePDFs: false)[0]
    var first = draft
    first.title = "Newer"
    first.composer = "Bach"
    let saved = try await store.save([first], originals: [draft], renamePDFs: false)[0]

    // The first stale title already matches the PDF stem. Neither stale
    // title calls movePDF, so a guard confined to that path is insufficient.
    for (title, rename) in [("Renamed", true), ("Old draft", false)] {
        var stale = draft
        stale.title = title
        stale.rating = 1
        let result = try? await store.save([stale], originals: [draft], renamePDFs: rename)
        precondition(result == nil, "Stale title overwrote newer metadata")
    }
    var other = scores[1], conflicting = draft
    other.title = "Should roll back"
    conflicting.composer = "Mozart"
    let batch = try? await store.save([other, conflicting], originals: [draft, scores[1]])
    let unchanged = try await queue.read { db in try Score.fetchOne(db, key: saved.id) }
    let remaining = try files.contentsOfDirectory(atPath: folder.path)
    precondition(batch == nil && unchanged == saved && Set(remaining) == Set(names))

    // A stale draft can independently add a rating and converge on a
    // composer already saved elsewhere, without undoing the newer title.
    var independent = draft
    independent.composer = first.composer
    independent.rating = 4
    let combined = try await store.save([independent], originals: [draft])[0]
    precondition(combined.title == first.title && combined.composer == first.composer && combined.rating == 4)
    print("PASS: stale metadata conflict without rename, disjoint edits, matching updates and rename batch rollback")
    try await checkInfoSetlists(combined, scores[1], in: store)
    try await checkImmediateMetadata(draft, in: store)
}

private func checkInfoSetlists(_ first: Score, _ other: Score, in store: ScoreStore) async throws {
    let queue = store.dbQueue
    let collections = CollectionsStore(dbQueue: queue)
    let one = first.id!, two = other.id!
    let a = try await collections.createSetlist(title: "A", scoreIDs: [one, one])
    let b = try await collections.createSetlist(title: "B", scoreIDs: [one])
    let aid = a.id!, bid = b.id!
    func snapshot(_ changes: [Int64: Bool]) async throws -> SetlistMembershipEdits {
        try await queue.read { db in
            let membership = try LibrarySnapshot.load(db)
            return SetlistMembershipEdits(destinations: [a, b].map(membership.destination(for:)),
                                          items: try SetlistItem.order(Column("position"), Column("id")).fetchAll(db),
                                          changes: changes)
        }
    }
    func reject(_ draft: SetlistMembershipEdits) async throws {
        let before = try await snapshot([:])
        var edited = first
        edited.title = "Uncommitted"
        do {
            try await store.save([edited], originals: [first], setlistEdits: draft)
            preconditionFailure("Accepted stale setlist draft")
        } catch CollectionsStore.ItemError.stale {}
        let after = try await snapshot([:])
        let saved = try await queue.read { try Score.fetchOne($0, key: one) }
        precondition(before.items == after.items && saved == first)
        precondition(!FileManager.default.fileExists(atPath: store.documentsURL.appendingPathComponent("Uncommitted.pdf").path))
    }

    // The first list is valid. Replacing an occurrence on the second list
    // with the same score invalidates the entire transaction.
    let stale = try await snapshot([aid: false, bid: false])
    let target = stale.destinations[1]
    let old = stale.items.first { $0.setlistID == bid }!
    try await collections.removeItems([old], from: target)
    try await collections.append(scoreIDs: [one], to: target)
    try await reject(stale)
    let competing = try await snapshot([bid: false])
    try await collections.append(scoreIDs: [one], to: target)
    try await reject(competing)

    let valid = try await snapshot([aid: true, bid: false])
    let scope = try await store.createLibrary(title: "Other library")
    try await store.selectLibrary(scope)
    try await reject(valid)
    let hidden = try await snapshot([aid: false])
    try await reject(hidden)
    try await store.selectLibrary(nil)

    // An Info draft captured in All Libraries must reject a destination
    // refiled elsewhere even when neither its name nor occurrences changed.
    let unfiled = try await queue.read { try LibrarySnapshot.load($0) }
    try await collections.editSetlists([b], title: nil, parentID: nil,
        libraryChange: SetlistLibraryChange(original: unfiled, libraryID: scope.id))
    try await reject(valid)
    let refiled = try await queue.read { try LibrarySnapshot.load($0) }
    try await collections.editSetlists([b], title: nil, parentID: nil,
        libraryChange: SetlistLibraryChange(original: refiled, libraryID: nil))

    // A later score conflict also rolls back already-staged membership writes.
    var conflict = first
    conflict.composer = "Stale"
    var proposed = conflict
    proposed.composer = "Discarded"
    let failed = try? await store.save([proposed], originals: [conflict], setlistEdits: valid)
    let after = try await snapshot([:])
    precondition(failed == nil && after.items == valid.items)

    // New cues survive both adding and removing. An already linked score
    // keeps its exact occurrences while the missing selection is appended once.
    try await collections.appendPlaceholder("Cue", to: aid)
    try await collections.appendPlaceholder("Keep", to: bid)
    var edited = first
    edited.tags = "New"
    let saved = try await store.save([edited, other], originals: [first, other], setlistEdits: valid)
    let final = try await snapshot([:])
    let added = final.items.filter { $0.setlistID == aid }
    let removed = final.items.filter { $0.setlistID == bid }
    precondition(saved.first?.tags == "New" && added.map(\.scoreID) == [one, one, nil, two])
    precondition(added.prefix(2).elementsEqual(valid.items.filter { $0.setlistID == aid }))
    precondition(removed.count == 1 && removed[0].placeholderTitle == "Keep")
    print("PASS: Info membership saves atomically, preserves unrelated cues and rejects stale scope and occurrences")
}


private func checkImmediateMetadata(_ original: Score, in store: ScoreStore) async throws {
    let queue = store.dbQueue
    func current() async throws -> Score? {
        try await queue.read { try Score.fetchOne($0, key: original.id) }
    }
    func reject(_ score: Score) async throws {
        let before = try await current()
        do { try await store.setFirstPageNumber(-9, for: score); preconditionFailure("Accepted stale numbering") }
        catch {}
        do { try await store.updateTempo(99, for: score); preconditionFailure("Accepted stale tempo") }
        catch {}
        let after = try await current()
        precondition(before == after)
    }

    // A rating or title edit in another window must not block numbering.
    try await store.setFirstPageNumber(-2, for: original)
    try await store.setFirstPageNumber(-2, for: original)
    do { try await store.setFirstPageNumber(8, for: original); preconditionFailure("Overwrote a newer offset") }
    catch ReaderStorage.Conflict.score {}
    try await store.updateTempo(80, for: original)
    try await store.updateTempo(81, for: original)
    let latest = try await current()!
    precondition(latest.firstPageNumber == -2 && latest.tempo == 81 && latest.rating == 4 && latest.title == "Newer")
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER skipImmediate BEFORE UPDATE OF firstPageNumber, tempo ON score
            BEGIN SELECT RAISE(IGNORE); END
            """)
    }
    try await reject(latest)
    try await queue.write { db in try db.execute(sql: "DROP TRIGGER skipImmediate") }
    for change in ["sha256 = 'other'", "addedAt = '2000-01-01 00:00:00'", "missingFilename = filename",
                   "deletedAt = CURRENT_TIMESTAMP"] {
        try await queue.write { db in
            try latest.update(db)
            try db.execute(sql: "UPDATE score SET \(change) WHERE id = ?", arguments: [latest.id])
        }
        try await reject(latest)
    }
    try await queue.write { db in _ = try latest.delete(db) }
    try await reject(latest)
    print("PASS: immediate page numbering and tempo reject stale, unavailable and ignored writes")
}

try await checkCSVStorage()

private func checkCSVStorage() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let library = try await store.createLibrary(title: "CSV")
    try await store.selectLibrary(library)
    let names = ["First.pdf", "Second.pdf"]
    let firstBytes = fixturePDF("First", pages: 1), prefix = fixturePDF("Second", pages: 1)
    let secondBytes = prefix + Data("\n% legacy revision\n".utf8)
    let firstURL = folder.appendingPathComponent(names[0]), secondURL = folder.appendingPathComponent(names[1])
    try firstBytes.write(to: firstURL)
    try secondBytes.write(to: secondURL)
    let imported = try await store.registerImported(filenames: names)
    let first = imported[0], id = imported[1].id!
    let second = try await queue.write { db in
        try db.execute(sql: "UPDATE score SET legacyPDFLength = ?, pageCount = 1 WHERE id = ?",
                       arguments: [prefix.count, id])
        return try Score.fetchOne(db, key: id)!
    }
    let originals = [first, second]
    var rename = first, rating = second
    rename.title = "Moved"
    rating.rating = 5
    let edits = [rename, rating]

    func reject(_ reason: String, batch: [Score], snapshot: [Score], activeID: Int64?) async throws {
        let before = try await queue.read { try Score.order(Column("id")).fetchAll($0) }
        let paths = try files.contentsOfDirectory(atPath: folder.path)
        let result = try? await store.saveCSV(batch, originals: snapshot, activeID: activeID, renamePDFs: true)
        let after = try await queue.read { try Score.order(Column("id")).fetchAll($0) }
        let remaining = try files.contentsOfDirectory(atPath: folder.path)
        let bytes = try Data(contentsOf: firstURL)
        precondition(result == nil && before == after && Set(paths) == Set(remaining) && bytes == firstBytes,
                     "Failed CSV rejection or rollback: \(reason)")
    }
    func stale(_ reason: String) async throws {
        try await reject(reason, batch: edits, snapshot: originals, activeID: library.id)
    }

    try await reject("duplicate", batch: [rating, rating], snapshot: originals, activeID: library.id)
    try await reject("missing original", batch: edits, snapshot: [first], activeID: library.id)
    var invalid = rating
    invalid.lastPage += 1
    try await reject("non-CSV field", batch: [invalid], snapshot: originals, activeID: library.id)
    try await reject("All to named", batch: edits, snapshot: originals, activeID: nil)
    try await store.selectLibrary(nil)
    try await stale("named to All")
    try await store.selectLibrary(library)
    try await store.setMembership(in: library, scores: [second], included: false)
    try await stale("removed from library")
    try await store.setMembership(in: library, scores: [second], included: true)

    // Change only the legacy suffix. Verifying just the original PDF would miss it.
    try (prefix + Data("\n% legacy replaced\n".utf8)).write(to: secondURL)
    try await stale("unscanned bytes")
    try secondBytes.write(to: secondURL)
    for change in ["filename = 'MovedElsewhere.pdf'", "missingFilename = filename", "deletedAt = CURRENT_TIMESTAMP",
                   "legacyPDFLength = NULL", "sha256 = 'other'", "addedAt = '2000-01-01 00:00:00'", "rating = 2"] {
        try await queue.write { db in
            try db.execute(sql: "UPDATE score SET \(change) WHERE id = ?", arguments: [id])
        }
        try await stale(change)
        try await queue.write { db in try second.update(db) }
    }
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER skipCSV BEFORE UPDATE OF rating ON score
            BEGIN SELECT RAISE(IGNORE); END
            """)
    }
    try await stale("ignored rating")
    try await queue.write { db in try db.execute(sql: "DROP TRIGGER skipCSV") }

    let document = AnnotationDocument(scoreID: id, sha256: second.sha256, addedAt: second.addedAt)
    try await CollectionsStore(dbQueue: queue).saveBookmark(nil, for: document, title: "Cue", startPage: 0, endPage: nil)
    let child = try await queue.read { db in try Score.availableEntries.filter(Column("parentScoreID") == id).fetchOne(db)! }
    try await store.setMembership(in: library, scores: [second], included: false)
    try await queue.write { db in
        try db.execute(sql: "INSERT OR IGNORE INTO library_score VALUES (?, ?)", arguments: [library.id, child.id])
    }
    try await stale("child-only membership")
    try await store.setMembership(in: library, scores: [second], included: true)
    try await reject("bookmark target", batch: [child], snapshot: [child], activeID: library.id)

    // Verify a real intervening rename, then use the live full snapshot for a fresh batch.
    var moved = second
    moved.title = "Elsewhere"
    let renamed = try await store.save([moved], originals: originals, renamePDFs: true)[0]
    precondition(renamed.filename != second.filename)
    try await stale("intervening rename")
    let full = [first, renamed, child]
    var updated = renamed
    updated.rating = 5
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET composer = 'Bach', title = 'Independent' WHERE id = ?", arguments: [id])
    }
    let count = try await store.saveCSV([rename, updated], originals: full, activeID: library.id, renamePDFs: true)
    let saved = try await queue.read { db in try Score.fetchOne(db, key: id)! }
    let published = try Data(contentsOf: folder.appendingPathComponent("Moved.pdf"))
    precondition(count == 2 && published == firstBytes && saved.filename == renamed.filename &&
                 saved.rating == 5 && saved.composer == "Bach" && saved.title == "Independent")
    try await store.selectLibrary(nil)
    let same = try await store.saveCSV([updated], originals: full, activeID: nil, renamePDFs: true)
    precondition(same == 0)
    try await queue.write { db in _ = try saved.delete(db) }
    let removed = try? await store.saveCSV([updated], originals: full, activeID: nil, renamePDFs: true)
    precondition(removed == nil)
    print("PASS: CSV current scope, physical identity, full legacy digest, concurrent edits and atomic rename rollback")
}

try await checkCSVItems()

private func checkCSVItems() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let library = try await store.createLibrary(title: "Recital")
    try await store.selectLibrary(library)
    let name = "Book.pdf", url = folder.appendingPathComponent(name)
    let bytes = fixturePDF("Book", pages: 3)
    try bytes.write(to: url)
    let id = try await store.registerImported(filenames: [name])[0].id!
    let parent = try await queue.write { db in
        try db.execute(sql: "UPDATE score SET pageCount = 3 WHERE id = ?", arguments: [id])
        return try Score.fetchOne(db, key: id)!
    }
    let document = AnnotationDocument(scoreID: id, sha256: parent.sha256, addedAt: parent.addedAt)
    let lists = CollectionsStore(dbQueue: queue)
    try await lists.saveBookmark(nil, for: document, title: "Solo", startPage: 0, endPage: nil)
    func rows() async throws -> [Score] {
        try await queue.read { try Score.order(Column("id")).fetchAll($0) }
    }
    let initial = try await rows()
    let page = initial.first { $0.isBookmark }!
    var draft = parent
    draft.id = nil
    draft.parentScoreID = id
    draft.title = "Solo"
    draft.bookmarkStart = 0
    draft.bookmarkEnd = 0
    draft.composer = "Bach"
    draft.firstPageNumber = 42
    // A second unchanged record from a full export may no longer exist.
    // Its missing file must not be read when only the first document changes.
    var unrelated = parent
    unrelated.id = id + 100
    unrelated.filename = "Unrelated.pdf"
    let added = try await store.saveCSV([], originals: initial + [unrelated], activeID: library.id, renamePDFs: true,
                                        matchedParentIDs: [id, id + 100], additions: [draft],
                                        removals: [], confirmedRemovalIDs: [])
    let snapshot = try await rows()
    let item = snapshot.first { $0.isItemBookmark }!
    precondition(added == 1 && snapshot.count == 3 && snapshot.contains(page) && item.title == draft.title &&
                 item.composer == draft.composer && item.firstPageNumber == nil && item.pageCount == 1)
    var range = item, renamed = parent
    range.bookmarkStart = 1
    range.bookmarkEnd = 2
    range.rating = 4
    renamed.title = "Concert"
    let edits = [range, renamed]
    func reject(_ reason: String, _ changes: [Score], _ originals: [Score], _ parents: Set<Int64>,
                adding: [Score] = []) async throws {
        let before = try await rows()
        let paperBefore = try Data(contentsOf: url)
        let result = try? await store.saveCSV(changes, originals: originals, activeID: library.id, renamePDFs: true,
                                              matchedParentIDs: parents, additions: adding, removals: [], confirmedRemovalIDs: [])
        let after = try await rows()
        let paper = try Data(contentsOf: url)
        precondition(result == nil && before == after && paper == paperBefore, "CSV Item rollback: \(reason)")
    }
    try await reject("unmatched parent", [range], snapshot, [])
    try await reject("hidden Item", [renamed], initial, [id])
    try await reject("duplicate title", [], snapshot, [id], adding: [draft])
    try await reject("Page target", [page], snapshot, [id])
    var invalid = range
    invalid.title = "solo"
    try await reject("changed title", [invalid], snapshot, [id])
    invalid = range
    invalid.bookmarkEnd = 3
    try await reject("invalid bounds", [invalid], snapshot, [id])
    // Leave the trigger-created child assignment in place to isolate parent access.
    try await queue.write { db in
        try db.execute(sql: "DELETE FROM library_score WHERE libraryID = ? AND itemID = ?", arguments: [library.id, id])
    }
    try await reject("child-only access", [range], snapshot, [id])
    try await store.setMembership(in: library, scores: [parent], included: true)
    try fixturePDF("Changed", pages: 3).write(to: url)
    try await reject("unchanged parent bytes replaced", [range], snapshot, [id])
    try bytes.write(to: url)
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET rating = 1 WHERE id = ?", arguments: [item.id])
    }
    try await reject("late Item conflict after parent rename", edits, snapshot, [id])
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET rating = ?, tags = 'Live' WHERE id = ?", arguments: [item.rating, item.id])
    }
    let changed = try await store.saveCSV(edits, originals: snapshot, activeID: library.id, renamePDFs: true,
                                          matchedParentIDs: [id], additions: [], removals: [], confirmedRemovalIDs: [])
    let saved = try await rows()
    let updated = saved.first { $0.id == item.id }!
    let bookmark = try await queue.read { try PageBookmark.fetchOne($0, key: item.bookmarkID)! }
    let untouched = saved.first { $0.id == page.id }!
    precondition(changed == 2 && updated.rating == 4 && updated.tags == "Live" && updated.pageCount == 2 &&
                 updated.parentFilename == "Concert.pdf" && updated.bookmarkID == item.bookmarkID &&
                 bookmark.startPage == 1 && bookmark.endPage == 2 && untouched.bookmarkEnd == nil &&
                 untouched.title == page.title && untouched.bookmarkStart == page.bookmarkStart)
    let stale = try? await store.saveCSV([range], originals: snapshot, activeID: library.id, renamePDFs: true,
                                         matchedParentIDs: [id], additions: [], removals: [], confirmedRemovalIDs: [])
    precondition(stale == nil)
    let virtualID = updated.id!
    var replacement = draft
    replacement.title = "Encore"
    let additions = [replacement]
    let liveParent = saved.first { $0.id == id }!
    var anotherRename = liveParent
    anotherRename.title = "Rollback"
    let batch = [anotherRename]
    func blocked(_ reason: String, _ victim: Score, _ confirmed: Set<Int64>) async throws {
        let before = try await rows()
        let count = try? await store.saveCSV(batch, originals: saved, activeID: library.id, renamePDFs: true,
                                             matchedParentIDs: [id], additions: additions, removals: [victim],
                                             confirmedRemovalIDs: confirmed)
        let after = try await rows()
        let paper = try Data(contentsOf: folder.appendingPathComponent("Concert.pdf"))
        precondition(count == nil && before == after && paper == bytes, "Unsafe CSV removal: \(reason)")
    }
    try await blocked("no confirmation", updated, [])
    try await blocked("wrong confirmation", updated, [id])
    try await blocked("Page", untouched, [untouched.id!])
    let other = try await store.createLibrary(title: "Other")
    try await queue.write { db in
        try db.execute(sql: "INSERT INTO library_score VALUES (?, ?)", arguments: [other.id, virtualID])
    }
    try await blocked("independent assignment", updated, [virtualID])
    try await queue.write { db in
        try db.execute(sql: "DELETE FROM library_score WHERE libraryID = ?", arguments: [other.id])
        try db.execute(sql: "UPDATE score SET composer = 'Newer' WHERE id = ?", arguments: [virtualID])
    }
    try await blocked("metadata changed since confirmation", updated, [virtualID])
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET composer = ? WHERE id = ?", arguments: [updated.composer, virtualID])
    }
    let list = try await lists.createSetlist(title: "Dependent", scoreIDs: [virtualID])
    try await blocked("setlist reference", updated, [virtualID])
    try await queue.write { db in
        try db.execute(sql: "DELETE FROM setlistItem WHERE setlistID = ?", arguments: [list.id])
        try db.execute(sql: """
            CREATE TEMP TRIGGER skipRemoval BEFORE DELETE ON pageBookmark
            BEGIN SELECT RAISE(IGNORE); END
            """)
    }
    try await blocked("ignored removal after addition and rename", updated, [virtualID])
    try await queue.write { db in try db.execute(sql: "DROP TRIGGER skipRemoval") }
    let membership = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(membership.scores[library.id]?.isSuperset(of: [virtualID, id]) == true)
    let replaced = try await store.saveCSV([], originals: saved, activeID: library.id, renamePDFs: false,
                                           matchedParentIDs: [id], additions: additions, removals: [updated],
                                           confirmedRemovalIDs: [virtualID])
    let result = try await rows()
    let encore = result.first { $0.isItemBookmark }!
    precondition(replaced == 2 && result.count == 3 && result.contains(untouched) && result.contains(liveParent)
                 && encore.id != virtualID && encore.title == "Encore" && encore.bookmarkID != updated.bookmarkID)
    let removed = try await store.saveCSV([], originals: result, activeID: library.id, renamePDFs: false,
                                          matchedParentIDs: [id], additions: [], removals: [encore],
                                          confirmedRemovalIDs: [encore.id!])
    let finalRows = try await rows()
    precondition(removed == 1 && Set(finalRows) == Set([liveParent, untouched]))
    print("PASS: CSV Item identity, range, Page isolation, confirmed removal, dependencies and rollback")
}
