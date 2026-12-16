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
    try await queue.write { db in
        var edited = editing
        edited.rating = 4
        try Score.saveMetadata([edited], originals: [editing], in: db)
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
    let running = Task { try await scanner.rescan() }
    for await _ in stream { break }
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

try await checkRescans()
try await checkDropboxRescans()
try await checkScoreCopies()
try await checkRearrangements()
try await checkTrash()
try await checkLibraryLinks()
try checkImportLayers()
