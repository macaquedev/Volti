import Foundation
import GRDB

// The host exercises staging and session decisions, not UIKit text rendering.
enum TextDocumentConverter {
    static func pdf(from url: URL) async throws -> Data { throw CocoaError(.fileReadUnsupportedScheme) }
}

extension AppModel {
    func invalidateNavigation() { navigationGeneration &+= 1 }
    var restoringLibrary: Bool { libraryAccess.restoring }
    var services: AppModel { self }
    var tabs: AppModel { self }
    var active: AppModel? { nil }
    var annotations: AppModel? { nil }
    func finishEditing(saving: Bool) -> Bool { true }
    var shell: AppModel { self }
    var panels: AppModel { self }
    var setlistsMenu: AppModel { self }
    enum Tool { case scan }
    enum Panel { case services, tool(Tool) }
    var hasScoreDraft: Bool { busy }
    func dismissPanel() {}
    func restoreLastScoreIfNeeded() {}
    func open(_ score: Score) { opened = score }
}

@MainActor
func checkScoreImport() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let docs = root.appendingPathComponent("Documents", isDirectory: true)
    try manager.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    try await checkImportStaging(root: root, docs: docs)
    let store = ScoreStore(dbQueue: try AppDatabase.makeInMemory(), documentsURL: docs)
    try await store.rescan()
    let score = try await store.dbQueue.read { db in try Score.fetchOne(db)! }
    let app = AppModel(score, store: store), session = ScoreImport()
    try await checkDroppedFiles(session, app: app, root: root)
    try await checkImportQuestions(session, app: app, root: root)
    try await checkArchiveReimport(session, app: app, root: root)
    try await checkHiddenImports(session, app: app, root: root)
    try await checkOpenInHandoffs(session, app: app, root: root)
}

private func checkImportStaging(root: URL, docs: URL) async throws {
    let manager = FileManager.default
    let local = docs.appendingPathComponent("J.pdf"), external = root.appendingPathComponent("J.pdf")
    let bytes = fixturePDF("Original", pages: 1), other = fixturePDF("Other", pages: 1)
    try bytes.write(to: local)
    try other.write(to: external)
    let text = root.appendingPathComponent("J.TXT")
    try Data("Contents".utf8).write(to: text)
    let batch = try await ScoreImportBatch.prepare([local, external, external, text], documents: docs)
    let staged = batch.items.map(\.url)
    precondition(staged[0] == local && staged[1] != staged[2] && staged[1] != external)
    precondition(batch.items.map(\.kind) == [.pdf, .pdf, .pdf, .text])
    try manager.removeItem(at: external)
    let frozen = try staged.map { try Data(contentsOf: $0) }
    precondition(frozen == [bytes, other, other, Data("Contents".utf8)])
    guard case .plain("Contents") = try TextDocument.read(staged[3]) else { preconditionFailure() }
    for ext in ["RTF", "DOCX"] {
        precondition(ScoreImportBatch.Kind(root.appendingPathComponent("J." + ext)) == .text)
    }
    let converted = try await batch.items[3].writeConvertedPDF(bytes)
    precondition(converted.lastPathComponent == "J.pdf" && converted != local)
    let overwrite = try? await batch.items[3].writeConvertedPDF(other)
    precondition(overwrite == nil)
    batch.cleanUp()
    precondition(manager.fileExists(atPath: local.path) && manager.fileExists(atPath: text.path))
    precondition((staged.dropFirst() + [converted]).allSatisfy { !manager.fileExists(atPath: $0.path) })

    try checkRejectedImports(root: root, docs: docs, local: local, text: text)
    let original = try Data(contentsOf: local)
    precondition(original == bytes)
    print("PASS: same-name staged files, in-place PDFs, private conversion, cleanup and rejected imports")
}

private func checkRejectedImports(root: URL, docs: URL, local: URL, text: URL) throws {
    let manager = FileManager.default
    let symlink = root.appendingPathComponent("Link.pdf")
    try manager.createSymbolicLink(at: symlink, withDestinationURL: local)
    try Data(count: TextDocument.maxBytes + 1).write(to: text)
    let oversized = root.appendingPathComponent("Large.4sc")
    try Data().write(to: oversized)
    let handle = try FileHandle(forWritingTo: oversized)
    try handle.truncate(atOffset: UInt64(ForScoreShare.maxBytes + 1))
    try handle.close()
    let unsupported = [URL(string: "https://invalid.example/J.pdf")!, root.appendingPathComponent("J.zip")]
    let valid = root.appendingPathComponent("Good.pdf")
    try manager.copyItem(at: local, to: valid)
    for invalid in unsupported + [root.appendingPathComponent("Missing.pdf"), symlink, text, oversized] {
        let failed = try? ScoreImportBatch([valid, invalid], documents: docs)
        failed?.cleanUp()
        precondition(failed == nil)
    }
}

private extension ScoreImport {
    func finish(in app: AppModel, expecting expected: [(ScoreImport.Question, ScoreImport.Choice)],
                cancelTask: Bool = false) async throws {
        var pending = expected[...]
        let deadline = ContinuousClock.now + .seconds(10)
        while self.running {
            precondition(ContinuousClock.now < deadline, "Import session stalled")
            if let question = self.question {
                precondition(pending.first?.0 == question, "Unexpected import question")
                let choice = pending.removeFirst().1
                if choice == .cancel && cancelTask { self.cancel() } else { self.respond(choice) }
            } else {
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        precondition(pending.isEmpty && self.progress == nil && self.question == nil && app.libraryAccess.importsInProgress == 0)
    }
}

@MainActor
private func checkDroppedFiles(_ session: ScoreImport, app: AppModel, root: URL) async throws {
    let manager = FileManager.default
    let store = app.store, docs = app.store.documentsURL
    // A clipboard or drop provider can remove its file before the next actor turn.
    let clipboard = try await OriginalPDFBatch([app.original], in: store).files()[0]
    let original = try DiskFile(url: store.fileURL(for: app.original))
    let external = root.appendingPathComponent(clipboard.filename)
    try clipboard.data.write(to: external)
    precondition(session.receive([external, external], in: app, source: .drop))
    precondition(!session.receive([external], in: app) && app.libraryAccess.importsInProgress == 1)
    try manager.removeItem(at: external)
    try await session.finish(in: app, expecting: [])
    let names = try manager.contentsOfDirectory(atPath: docs.path).sorted()
    precondition(names == ["J 2.pdf", "J 3.pdf", "J.pdf"] && app.opened?.filename == "J 2.pdf")
    let files = try names.map { try DiskFile(url: docs.appendingPathComponent($0)) }
    let bytes = try files.map { try Data(contentsOf: $0.url) }
    precondition(files.last == original && Set(files.map(\.identity)).count == 3)
    precondition(bytes.allSatisfy { $0 == clipboard.data })
}

@MainActor
private func checkImportQuestions(_ session: ScoreImport, app: AppModel, root: URL) async throws {
    let score = app.original, store = app.store
    let bytes = try store.pdfSource(for: score).data()
    let originalFile = try DiskFile(url: store.fileURL(for: score))
    let listURL = root.appendingPathComponent("Recital.4SS")
    let singleURL = root.appendingPathComponent("J.4sc")
    let entries = (0..<2).map { _ in
        SetlistExport.Entry(scoreID: 1, title: "J", filename: "J.pdf", identifier: UUID())
    }
    let archiveMetadata = ForScoreMetadata(composer: "Archived composer", tags: "Included", tempo: 99)
    let list = try SetlistExport(title: "Recital", entries: entries).data(
        for: .includeScores, filesByID: [1: .init(pdf: bytes, metadata: archiveMetadata)])
    let single = try ForScoreFile(pdf: bytes).data(filename: "J.pdf", title: "J")
    try single.write(to: listURL)
    try list.write(to: singleURL)
    for wrong in [listURL, singleURL] {
        app.errorMessage = nil
        precondition(session.receive([wrong], in: app))
        try await session.finish(in: app, expecting: [])
        precondition(app.errorMessage != nil)
    }
    app.errorMessage = nil
    try list.write(to: listURL)
    let collections = CollectionsStore(dbQueue: store.dbQueue)
    let target = try await collections.createSetlist(title: "Recital")
    try await collections.appendPlaceholder("Keep this cue", to: target.id!)
    let originalList = try await store.existingShareList(named: "Recital")
    let originalScore = try await store.dbQueue.write { db in
        try db.execute(sql: "UPDATE score SET composer = 'Local composer', tags = 'Keep', tempo = 72 WHERE id = ?",
                       arguments: [score.id])
        return try Score.fetchOne(db, key: score.id!)!
    }
    let prompt = ScoreImport.Question.list("Recital"), versions = ScoreImport.Question.scores("Recital.4SS")
    precondition(session.receive([listURL], in: app))
    try await session.finish(in: app, expecting: [(prompt, .skip)])
    precondition(session.receive([listURL], in: app))
    try await session.finish(in: app, expecting: [(prompt, .overwrite), (versions, .cancel)])
    precondition(session.receive([listURL], in: app))
    try await session.finish(in: app, expecting: [(prompt, .duplicate), (versions, .cancel)], cancelTask: true)
    let untouched = try await store.existingShareList(named: "Recital")
    let noCopy = try await store.existingShareList(named: "Recital 2")
    precondition(untouched == originalList && noCopy == nil && app.errorMessage == nil)
    let afterCancel = try await store.dbQueue.read { db in try Score.fetchOne(db, key: score.id!) }
    precondition(afterCancel == originalScore)
    precondition(session.receive([listURL], in: app))
    try await session.finish(in: app, expecting: [(prompt, .overwrite), (versions, .existing), (.complete, .ok)])
    let replaced = try await store.existingShareList(named: "Recital")
    precondition(replaced?.list.id == target.id && replaced?.items.map(\.scoreID) == [score.id, score.id])
    precondition(session.receive([listURL], in: app))
    try await session.finish(in: app, expecting: [(prompt, .duplicate), (versions, .duplicate), (.complete, .ok)])
    let copy = try await store.existingShareList(named: "Recital 2")
    precondition(Set(copy!.items.compactMap(\.scoreID)).count == 2 && app.errorMessage == nil)
    let copies = try await store.dbQueue.read { db in try Score.fetchAll(db, keys: copy!.items.compactMap(\.scoreID)) }
    precondition(copies.count == 2 && copies.allSatisfy { ForScoreMetadata($0) == archiveMetadata })
    let afterDuplicate = try await store.dbQueue.read { db in try Score.fetchOne(db, key: score.id!) }
    let afterFile = try DiskFile(url: originalFile.url)
    let afterBytes = try Data(contentsOf: originalFile.url)
    precondition(afterDuplicate == originalScore && afterFile == originalFile && afterBytes == bytes)
    print("PASS: disposable clipboard files, share mismatch, ordered import prompts, cancellation and repeated scores")
}

@MainActor
private func checkArchiveReimport(_ session: ScoreImport, app: AppModel, root: URL) async throws {
    let store = app.store
    let archive = root.appendingPathComponent("Suite.4sc")
    let data = fixturePDF("Suite", pages: 1)
    let metadata = ForScoreMetadata(composer: "Composer", genres: "Genre", tags: "Tag", labels: "Label",
                                    reference: "Demo", tempo: 88, durationSeconds: 83)
    try ForScoreFile(pdf: data, metadata: metadata).data(filename: "Suite.pdf", title: "Suite").write(to: archive)
    func reimport(expecting filename: String) async throws -> Int64 {
        precondition(session.receive([archive], in: app))
        try await session.finish(in: app, expecting: [])
        guard let opened = app.opened, let id = opened.id else { preconditionFailure("Expected imported score") }
        precondition(app.errorMessage == nil && opened.filename == filename && opened.title == "Suite")
        precondition(ForScoreMetadata(opened) == metadata)
        return id
    }
    let original = try await reimport(expecting: "Suite.pdf")
    try await store.dbQueue.write { db in
        try db.execute(sql: "UPDATE score SET title = 'Local', composer = 'Edited' WHERE id = ?", arguments: [original])
    }
    let copy = try await reimport(expecting: "Suite 2.pdf")
    let rows = try await store.dbQueue.read { db in try Score.fetchAll(db, keys: [original, copy]) }
    precondition(rows.count == 2 && original != copy)
    let edited = rows.first { $0.id == original }
    precondition(edited?.title == "Local" && edited?.composer == "Edited")
    for row in rows {
        let bytes = try store.pdfSource(for: row).data()
        precondition(bytes == data)
    }
    print("PASS: standalone reimport keeps edited metadata, opens an independent numbered file with archived fields")
}

@MainActor
private func checkHiddenImports(_ session: ScoreImport, app: AppModel, root: URL) async throws {
    let store = app.store
    let normal = root.appendingPathComponent("A.pdf")
    let hidden = root.appendingPathComponent(".A.pdf")
    let local = store.documentsURL.appendingPathComponent("..Part.2.PDF")
    let archive = root.appendingPathComponent("Encore.4sc")
    let data = fixturePDF("Visible", pages: 1)
    let other = fixturePDF("Hidden", pages: 2)
    try data.write(to: normal)
    try other.write(to: hidden)
    try other.write(to: local)
    try ForScoreFile(pdf: data).data(filename: "Encore.pdf", title: "Encore").write(to: archive)

    // A skipped hidden entry used to fail registration of the entire first
    // group, leaving untracked files behind and blocking the following archive.
    precondition(session.receive([normal, hidden, local, archive], in: app, source: .drop))
    try await session.finish(in: app, expecting: [])
    precondition(app.errorMessage == nil && app.opened?.filename == "A.pdf")
    let names = ["A.pdf", "A 2.pdf", "Part.2.PDF", "Encore.pdf"]
    let urls = names.map { store.documentsURL.appendingPathComponent($0) }
    let bytes = try urls.map { try Data(contentsOf: $0) }
    let originals = try [normal, hidden, local].map { try Data(contentsOf: $0) }
    precondition(bytes == [data, other, other, data] && originals == [data, other, other])
    let visible = try await store.registerImported(filenames: names)
    let reused = try await store.importFiles(urls)
    precondition(visible.map(\.filename) == names && reused.map(\.id) == visible.map(\.id))
    precondition(!FileManager.default.fileExists(atPath: store.documentsURL.appendingPathComponent(".A.pdf").path))
    precondition(store.uniqueDestination(for: "....pdf").lastPathComponent == "Score.pdf")
    precondition(GeneratedPDF.filename(named: ".\u{301}Prelude") == "Prelude.pdf")
    print("PASS: visible imports of leading-dot PDFs, collisions, local originals, following archive and reuse")
}

@MainActor
private func checkOpenInHandoffs(_ session: ScoreImport, app: AppModel, root: URL) async throws {
    let manager = FileManager.default
    let docs = app.store.documentsURL
    let names = ["Arrival.pdf", "Interlude.pdf", "Finale.pdf"]
    let incoming = names.map { root.appendingPathComponent($0) }
    let published = names.map { docs.appendingPathComponent($0) }
    let expected = names.map { fixturePDF($0, pages: 1) }
    app.opened = nil
    // All three callbacks run before the first import task gets a turn.
    for (url, data) in zip(incoming, expected) {
        try data.write(to: url)
        precondition(session.receive([url], in: app, source: .openIn))
        try manager.removeItem(at: url)
    }
    precondition(app.libraryAccess.importsInProgress == 1)
    try await session.finish(in: app, expecting: [])
    let actual = try published.map { try Data(contentsOf: $0) }
    precondition(actual == expected && app.opened?.filename == names.last && app.errorMessage == nil)

    // A cancelled batch must not discard the next one or steal newer navigation.
    app.opened = nil
    precondition(session.receive([published[0]], in: app))
    try expected[1].write(to: incoming[1])
    precondition(session.receive([incoming[1]], in: app, source: .openIn))
    try manager.removeItem(at: incoming[1])
    app.invalidateNavigation()
    session.cancel()
    try await session.finish(in: app, expecting: [])
    let duplicate = try Data(contentsOf: docs.appendingPathComponent("Interlude 2.pdf"))
    precondition(duplicate == expected[1] && app.opened == nil && app.errorMessage == nil)

    // An in-place PDF can be replaced under the same name before its turn.
    precondition(session.receive([published[0]], in: app))
    precondition(session.receive([published[2]], in: app, source: .openIn))
    try expected[1].write(to: published[2], options: .atomic)
    try await session.finish(in: app, expecting: [])
    precondition(app.opened == nil && app.errorMessage != nil)
    let replacement = try Data(contentsOf: published[2])
    precondition(replacement == expected[1])
    print("PASS: queued PDF handoffs, callback lifetime, cancellation, navigation and file replacement")
}
