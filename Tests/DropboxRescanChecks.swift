import Foundation
import GRDB

// Offline substitutes for Apple frameworks and networking only. A file's bytes stand in for its digest.
#if os(Linux)
typealias OSStatus = Int32
extension URL {
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}
#endif

#if !canImport(CryptoKit)
enum FileHash {
    static func sha256(of data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    static func sha256(of url: URL) throws -> String { try sha256(of: Data(contentsOf: url)) }
}
#endif

enum DropboxContentHash {
    static func of(_ url: URL, length: Int64? = nil) throws -> String { try FileHash.sha256(of: url) }
}

extension ScannedFile {
    init(file: DiskFile) throws {
        let data = try Data(contentsOf: file.url)
        // Ordinary scan fixtures include deliberately concatenated or non-PDF
        // files. Only the staged import simulates actual PDFKit inspection.
        let staged = file.url.deletingLastPathComponent().lastPathComponent.hasPrefix(".copy-")
        let pages = staged ? try PDFFile(bytes: Array(data)).pages().count : 1
        self.init(file: file, sha256: FileHash.sha256(of: data), pageCount: pages,
                  firstPageNumber: nil, title: file.name, composer: nil)
    }
}

@MainActor
final class TransferCenter {
    private var active: Set<UUID> = []
    private(set) var directions: [TransferDirection] = []
    private(set) var results: [Error?] = []

    func begin(name: String, direction: TransferDirection) -> UUID {
        let id = UUID()
        active.insert(id)
        directions.append(direction)
        return id
    }
    func update(_ id: UUID, progress: Double) {}
    func finish(_ id: UUID, error: Error?) {
        let removed = active.remove(id)
        precondition(removed != nil, "Unknown or already finished ticket")
        results.append(error)
    }
}

struct DropboxClient: Sendable {
    static let maximumUploadSize: Int64 = 1024
    let entries: [DropboxEntry]
    var uploadHandler: (@Sendable (URL) async throws -> DropboxEntry)?
    func listFolderEntirely(path: String, recursive: Bool) async throws -> (entries: [DropboxEntry], cursor: String) {
        (entries, "fixture")
    }
    func listFolderContinue(cursor: String) async throws -> DropboxPage { fatalError("Unexpected cursor") }
    func metadata(fileID: String) async throws -> DropboxEntry { fatalError("Unexpected metadata lookup") }
    func upload(fileURL: URL, to path: String, overwrite: Bool, progress: @Sendable (Double) -> Void) async throws -> DropboxEntry {
        guard let uploadHandler else { fatalError("Unexpected upload of \(fileURL)") }
        return try await uploadHandler(fileURL)
    }
    func download(fileID: String, to url: URL, progress: @Sendable (Double) -> Void) async throws -> DropboxEntry {
        precondition(fileID != "linked", "Never fetch a missing linked file during sync")
        let entry = entries.first { $0.id == fileID }!
        try Data(entry.contentHash!.utf8).write(to: url)
        return entry
    }
}

@MainActor
private func checkManualBatches(_ worker: DropboxTransferWorker) async {
    var events: [String] = []
    await worker.runManualBatch([4, 2, 2, 3, 1, 5]) { _, item in
        events.append(String(item))
        if item == 4 { throw DropboxError.reauthRequired }
        if item == 2 { throw URLError(.cancelled) }
        if item == 1 { throw CancellationError() }
    } onFailure: { error in
        if case DropboxError.reauthRequired = error {
            events.append("reauth")
        } else if error is CancellationError {
            events.append("stop")
        } else {
            precondition((error as? URLError)?.code == .cancelled)
            events.append("url")
        }
    }
    precondition(events == ["4", "reauth", "2", "url", "2", "url", "3", "1", "stop"])
    print("PASS: ordered manual transfers report URL cancellation and continue until Swift cancellation")
}

@MainActor
func checkDropboxRescans() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: directory)
    func entry(_ id: String, _ bytes: String, rev: String = "2") -> DropboxEntry {
        DropboxEntry(kind: .file, id: id, name: id + ".pdf", pathLower: "/" + id, pathDisplay: "/" + id,
                     rev: rev, size: Int64(bytes.utf8.count), serverModified: nil, contentHash: bytes)
    }
    let local = directory.appendingPathComponent("linked.pdf")
    let other = directory.appendingPathComponent("other.pdf")
    try Data("original".utf8).write(to: local)
    try Data("unlinked".utf8).write(to: other)
    try await store.rescan()
    let imported = try await store.registerImported(filenames: ["linked.pdf"])
    try await store.linkOrigin(for: imported[0], accountID: "A", remote: entry("linked", "original", rev: "1"))
    let origin = try await store.originIndex()["A|linked"]!
    try await store.flagRemoteDeleted(for: origin)
    let stale = try await store.removedFromDropbox().first!
    try FileManager.default.removeItem(at: local)
    try FileManager.default.removeItem(at: other)
    try await store.rescan()
    let index = try await store.originIndex()
    let removed = try await store.removedFromDropbox()
    let uploads = try await store.scoresWithoutOrigin()
    let updates = try await store.scoresWithOrigin(accountID: "A")
    precondition(index.isEmpty && removed.isEmpty && uploads.isEmpty && updates.isEmpty)
    try await store.deleteRemovedDropboxScore(stale)
    try await store.keepRemovedDropboxScore(stale)
    let pending = directory.appendingPathComponent("in-flight.tmp")
    try Data("changed".utf8).write(to: pending)
    let skipped = try await store.installDownload(
        from: pending, remote: entry("linked", "changed"), accountID: "A", policy: .overwrite, automatic: true)
    precondition(skipped == nil && FileManager.default.fileExists(atPath: pending.path))
    try FileManager.default.removeItem(at: pending)
    let client = DropboxClient(entries: [entry("linked", "changed"), entry("renamed", "unlinked"), entry("new", "new")])
    let engine = DropboxSyncEngine(accountID: "A", client: client, store: store, center: TransferCenter())
    let worker = DropboxTransferWorker(accountID: "A", client: client, store: store, center: TransferCenter())
    await checkManualBatches(worker)
    let uploaded = try await worker.upload(stale, toFolder: "", policy: .duplicate)
    precondition(!uploaded && worker.center.directions.isEmpty)
    let config = DropboxSyncConfig(accountID: "A", folderPath: "", folderDisplay: "/", includeSubfolders: false, uploadLocalImports: true)
    let counts = try await engine.syncFolder(config)
    precondition(counts.downloaded == 1 && counts.uploaded == 0 && counts.updated == 0)
    // Both the renamed missing score and the new score transfer, but only the latter installs.
    precondition(engine.center.directions == [.download, .download])
    precondition(engine.center.results.count == 2 && engine.center.results.allSatisfy { $0 == nil })
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    precondition(files == ["new.pdf"])
    try Data("original".utf8).write(to: local)
    try await store.rescan()
    let restored = try await store.originIndex()
    precondition(restored["A|linked"]?.id == stale.id && restored["A|linked"]?.dropboxRev == "1")
    precondition(restored["A|new"]?.filename == "new.pdf")
    try await checkSourceUploads(queue, store, directory, entry("source", "clean PDF"))
    try Data("revision".utf8).write(to: pending)
    let revision = entry("linked", try DropboxContentHash.of(pending))
    do {
        _ = try await store.installDownload(from: pending, remote: entry("linked", "bad hash"),
                                            accountID: "A", policy: .overwrite)
        preconditionFailure("Do not install a corrupt linked revision")
    } catch CocoaError.fileReadCorruptFile {}
    try Data("other file".utf8).write(to: local, options: .atomic)
    do {
        _ = try await store.installDownload(from: pending, remote: revision, accountID: "A", policy: .overwrite)
        preconditionFailure("Do not replace an unscanned local replacement")
    } catch CocoaError.fileReadUnknown {}
    let untouched = try String(contentsOf: local, encoding: .utf8)
    precondition(untouched == "other file")
    try Data("original".utf8).write(to: local)
    let applied = try await store.installDownload(from: pending, remote: revision, accountID: "A", policy: .overwrite)
    try await store.rescan()
    let revised = try await store.originIndex()["A|linked"]
    precondition(applied?.id == stale.id && revised?.id == stale.id && revised?.dropboxRev == "2")
    let digest = try FileHash.sha256(of: local)
    precondition(revised?.sha256 == digest)
    try await checkHiddenDownload(store, remote: entry(".Part.2", "download"))
    print("PASS: verified linked revisions retain identity, stale and corrupt replacements are rejected")
    print("PASS: hidden Dropbox origins reserved, unrelated downloads work, identical return keeps link and revision")
}


private func checkHiddenDownload(_ store: ScoreStore, remote: DropboxEntry) async throws {
    let directory = store.documentsURL
    let hidden = directory.appendingPathComponent(remote.name)
    let local = directory.appendingPathComponent("Part.2.pdf")
    let pending = directory.appendingPathComponent("Pending.tmp")
    try Data("private".utf8).write(to: hidden)
    try Data("visible".utf8).write(to: local)
    try Data("download".utf8).write(to: pending)
    let skipped = try await store.installDownload(from: pending, remote: remote, accountID: "A", policy: .cancel)
    precondition(skipped == nil)
    do {
        _ = try await store.installDownload(from: pending, remote: remote, accountID: "A", policy: .overwrite)
        preconditionFailure("Redirected a hidden download")
    } catch CocoaError.fileWriteInvalidFileName {}
    let copy = try await store.installDownload(from: pending, remote: remote, accountID: "A", policy: .duplicate)
    precondition(copy?.filename == "Part.2 2.pdf" && copy?.dropboxFileID == remote.id)
    let bytes = try [hidden, local, directory.appendingPathComponent("Part.2 2.pdf")].map { try Data(contentsOf: $0) }
    precondition(bytes == ["private", "visible", "download"].map { Data($0.utf8) })
    print("PASS: hidden Dropbox names use visible duplicate destinations and cannot redirect overwrites")
}

private actor UploadProbe {
    var received: [URL] = []

    func inspect(_ url: URL, original: URL, expected: Data) throws {
        precondition(url != original)
        let bytes = try Data(contentsOf: url)
        precondition(bytes == expected)
        received.append(url)
    }
}

@MainActor
private func checkSourceUploads(_ queue: DatabaseQueue, _ store: ScoreStore, _ directory: URL, _ remote: DropboxEntry) async throws {
    let source = directory.appendingPathComponent("source.pdf")
    let base = Data("clean PDF".utf8)
    let legacy = base + Data("private notes".utf8)
    try legacy.write(to: source)
    try await store.rescan()
    let score = try await queue.write { db in
        try db.execute(sql: "UPDATE score SET legacyPDFLength = ? WHERE filename = 'source.pdf'", arguments: [base.count])
        return try Score.available.filter(Column("filename") == "source.pdf").fetchOne(db)!
    }
    let probe = UploadProbe()
    let client = DropboxClient(entries: []) { url in
        try await probe.inspect(url, original: source, expected: base)
        throw CancellationError()
    }
    let worker = DropboxTransferWorker(accountID: "A", client: client, store: store, center: TransferCenter())
    do {
        try await worker.upload(score, toFolder: "", policy: .duplicate)
        preconditionFailure("Expected interrupted transfer")
    } catch is CancellationError {}
    precondition(worker.center.directions == [.upload] && worker.center.results.count == 1)
    precondition(worker.center.results[0] is CancellationError)
    let staged = await probe.received
    precondition(staged.count == 1 && !FileManager.default.fileExists(atPath: staged[0].path))
    let unchanged = try Data(contentsOf: source)
    precondition(unchanged == legacy)

    for length in [Int64(0), Int64(legacy.count), Int64(legacy.count + 1)] {
        var invalid = score
        invalid.legacyPDFLength = length
        do {
            _ = try store.pdfSource(for: invalid).data()
            preconditionFailure("Invalid revision boundary exposed private notes")
        } catch CocoaError.fileReadCorruptFile {}
    }
    var imported = score
    imported.legacyPDFLength = nil
    let complete = try store.pdfSource(for: imported).data()
    precondition(complete == legacy, "Unrelated imported revisions must remain part of the source")
    try Data(repeating: 42, count: legacy.count).write(to: source)
    precondition(complete == legacy, "Snapshot followed a change to the underlying file")
    for row in [imported, score] {
        do {
            _ = try store.pdfSource(for: row).data()
            preconditionFailure("Accepted a replacement under the old filename")
        } catch CocoaError.fileReadUnknown {}
    }
    do {
        try await worker.upload(score, toFolder: "", policy: .duplicate)
        preconditionFailure("Sent the replacement")
    } catch CocoaError.fileReadUnknown {}
    precondition(worker.center.results.count == 2)
    precondition((worker.center.results[1] as? CocoaError)?.code == .fileReadUnknown)
    let attempts = await probe.received
    precondition(attempts.count == 1)
    try legacy.write(to: source)
    let successful = DropboxClient(entries: []) { url in
        try await probe.inspect(url, original: source, expected: base)
        return remote
    }
    try await DropboxTransferWorker(accountID: "A", client: successful, store: store, center: TransferCenter())
        .upload(score, toFolder: "", policy: .duplicate)
    let completed = await probe.received
    precondition(completed.count == 2 && !FileManager.default.fileExists(atPath: completed[1].path))
    // Force a different link to win while the mock request is suspended.
    let linked = try await store.originIndex()
    precondition(linked["A|source"]?.id == score.id)
    try await store.keepRemovedDropboxScore(linked["A|source"]!)
    let flagged = try await store.flagRemoteDeleted(for: linked["A|source"]!)
    precondition(flagged, "Keep must ignore an origin still present remotely")
    let removed = try await store.originIndex()["A|source"]!
    try await store.keepRemovedDropboxScore(removed)
    let kept = try await store.currentDropboxScore(score)
    precondition(kept?.id == score.id && kept?.dropboxPath == nil && kept?.dropboxContentHash == nil)
    let racing = DropboxClient(entries: []) { _ in
        try await store.linkOrigin(for: score, accountID: "B", remote: remote)
        return remote
    }
    try await DropboxTransferWorker(accountID: "A", client: racing, store: store, center: TransferCenter())
        .upload(score, toFolder: "", policy: .duplicate)
    let winner = try await store.originIndex()
    precondition(winner["B|source"]?.id == score.id && winner["A|source"] == nil, "Late upload replaced a newer link")
    let staleRemoval = try await store.flagRemoteDeleted(for: linked["A|source"]!)
    let staleAdoption = try await store.linkOrigin(for: score, accountID: "A", remote: remote)
    let duplicate = try await store.linkOrigin(for: linked["A|new"]!, accountID: "B", remote: remote)
    precondition(!staleRemoval && !staleAdoption && !duplicate)
    let retried = try await worker.upload(score, toFolder: "", policy: .duplicate)
    precondition(!retried)
    // The same local ID and remote file ID are now removed under a different account.
    try await store.flagRemoteDeleted(for: winner["B|source"]!)
    try await store.keepRemovedDropboxScore(removed)
    let retained = try await store.originIndex()["B|source"]
    precondition(retained?.id == score.id && retained?.dropboxRemoteDeleted == true)
    try await store.unlinkAccount("B")
    let afterUnlink = try await store.originIndex()
    precondition(afterUnlink["B|source"] == nil && afterUnlink["A|new"] != nil)
    print("PASS: Keep only clears the displayed removed origin and account cleanup stays scoped")
    print("PASS: late transfer, stale metadata and duplicate ownership cannot overwrite a newer Dropbox link")
    print("PASS: verified clean source, independent imported revision, replacement rejected, temporary uploads cleaned up")
}
