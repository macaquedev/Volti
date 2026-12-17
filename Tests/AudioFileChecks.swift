import Foundation
import GRDB

// Stand in only for the iPad paths and the media framework's audio probe.
struct AudioFileItem: Identifiable, Sendable {
    let id: ScoreTrack
    let name: String
    let artist: String?
    let album: String?
    let isRecording: Bool
    let url: URL
    let identity: DiskFile

    static let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    static let bytes = Data("synthetic audio".utf8)

    static func directory(for track: ScoreTrack) throws -> URL {
        switch track {
        case .document: root.appendingPathComponent("Documents", isDirectory: true)
        case .file: root.appendingPathComponent("Audio", isDirectory: true)
        case .music: throw CocoaError(.fileWriteNoPermission)
        }
    }

    static func validate(_ url: URL) throws {
        guard url.pathExtension.lowercased() == "m4a", try Data(contentsOf: url) == bytes
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    static func item(_ url: URL, as track: ScoreTrack? = nil) throws -> Self {
        let name = url.lastPathComponent
        return try Self(id: track ?? .document(name), name: name, artist: "Artist", album: "Album",
                        isRecording: name.contains("Recording"), url: url, identity: DiskFile(url: url))
    }
}

func checkAudioFiles() async throws {
    precondition(ScoreTrack.file("an-old-name.m4a").displayName == "an-old-name.m4a")
    precondition(ScoreTrack.document("AF123456-Recording 1.m4a").privatePrefix.isEmpty)
    precondition(!ScoreTrack.document("Recording 1.m4a").isRecording)
    precondition(ScoreTrack.file("AF123456-Recording 1.M4A").isRecording)
    precondition(ScoreTrack.file("AF123456-Recording 1.M4A").displayName == "Recording 1.M4A")
    let manager = FileManager.default
    let source = ScoreTrack.document("Original.m4a")
    let docs = try AudioFileItem.directory(for: source)
    let local = try AudioFileItem.directory(for: .file("Recording"))
    try manager.createDirectory(at: docs, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: AudioFileItem.root) }
    try manager.createDirectory(at: local, withIntermediateDirectories: true)
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: docs)
    let url = docs.appendingPathComponent("Original.m4a")
    let recording = local.appendingPathComponent("AF123456-Recording 1.M4A")
    try AudioFileItem.bytes.write(to: url)
    try AudioFileItem.bytes.write(to: recording)
    let original = try AudioFileItem.item(url)
    let take = try AudioFileItem.item(recording, as: .file(recording.lastPathComponent))
    let title = "Étude #2"
    try await queue.write { db in
        let data = try ScoreTrack.encode([take.id, source, .music(7)])
        try db.execute(sql: """
            INSERT INTO score(filename, title, addedAt, sha256, fileSize, modifiedAt, audioData)
            VALUES ('A.pdf','A',CURRENT_TIMESTAMP,'a',1,CURRENT_TIMESTAMP,?),
                   ('B.pdf','B',CURRENT_TIMESTAMP,'b',1,CURRENT_TIMESTAMP,?),
                   ('.Missing/3','C',CURRENT_TIMESTAMP,'c',1,CURRENT_TIMESTAMP,?);
            UPDATE score SET deletedAt = CURRENT_TIMESTAMP WHERE title = 'B';
            UPDATE score SET missingFilename = 'C.pdf' WHERE title = 'C';
            """, arguments: [data, data, data])
    }
    let ghost = ScoreTrack.document("Ghost.m4a")
    let defaults = UserDefaults.standard
    let sourceKey = LinkedTrackKey.settings(scoreID: 1, track: source)
    let ghostKey = LinkedTrackKey.settings(scoreID: 1, track: ghost)
    let resultKey = LinkedTrackKey.settings(scoreID: 1, track: .document("étude #2.m4a"))
    let cues = Data("per-score settings".utf8)
    defaults.set(cues, forKey: sourceKey)
    let failedKey = LinkedTrackKey.settings(scoreID: 1, track: .document("Fail.m4a"))
    defer { for key in [sourceKey, ghostKey, resultKey, failedKey] { defaults.removeObject(forKey: key) } }
    try await checkAudioRejections(original, store: store)
    // Failure on the second, deleted score rolls back both file and SQL,
    // and must not run the first score's post-commit settings transfer.
    precondition(defaults.data(forKey: sourceKey) == cues && defaults.data(forKey: failedKey) == nil)
    let refreshed = try AudioFileItem.item(url)
    do {
        try await queue.write { db in
            try ScoreTrack.replace(source, with: ghost, in: db)
            throw CocoaError(.userCancelled)
        }
    } catch CocoaError.userCancelled {}
    precondition(defaults.data(forKey: sourceKey) == cues && defaults.data(forKey: ghostKey) == nil)
    try await queue.write { db in
        try ScoreTrack.replace(source, with: ghost, in: db)
    }
    precondition(defaults.data(forKey: sourceKey) == nil && defaults.data(forKey: ghostKey) == cues)
    do { _ = try await store.renameAudioFile(refreshed, to: "ghost"); preconditionFailure("Hijacked missing links") }
    catch CocoaError.fileWriteFileExists {}
    try await queue.write { db in
        try ScoreTrack.replace(ghost, with: source, in: db)
    }
    let renamed = try await store.renameAudioFile(refreshed, to: title)
    precondition(renamed.name == "Étude #2.m4a" && renamed.id == .document(renamed.name))
    precondition(renamed.album == original.album && renamed.artist == original.artist)
    let lower = try await store.renameAudioFile(renamed, to: "étude #2")
    precondition(defaults.data(forKey: resultKey) == cues && defaults.data(forKey: sourceKey) == nil)
    let result = try await store.renameAudioFile(take, to: "Take 2")
    precondition(result.id == .file("AF123456-Take 2.M4A") && result.name == "Take 2.M4A" && result.isRecording)
    try await queue.write { db in
        let scores = try Score.fetchAll(db)
        precondition(scores.count == 3 && scores.allSatisfy { $0.audioTracks == [result.id, lower.id, .music(7)] })
        try db.execute(sql: "UPDATE score SET audioData=NULL WHERE title='A'")
    }
    do { try await store.deleteAudioFiles([result, lower]); preconditionFailure("Deleted a hidden score's links") }
    catch CocoaError.fileWriteUnknown {}
    try await queue.write { db in try db.execute(sql: "UPDATE score SET audioData=NULL") }
    do { try await store.deleteAudioFiles([lower, lower]); preconditionFailure("Duplicate batch entry") } catch {}
    do { try await store.deleteAudioFiles([lower, take]); preconditionFailure("Partial stale delete") } catch {}
    let unchanged = try DiskFile(url: lower.url)
    precondition(unchanged == lower.identity)
    try await store.deleteAudioFiles([lower, result])
    for folder in [docs, local] {
        let contents = try manager.contentsOfDirectory(atPath: folder.path)
        precondition(contents.isEmpty)
    }
    print("PASS: verified audio rename, hidden links, recording identity, rollback and batch deletion")
}

private func checkAudioRejections(_ item: AudioFileItem, store: ScoreStore) async throws {
    let files = FileManager.default
    let docs = store.documentsURL
    func reject(_ candidate: AudioFileItem) async {
        do { _ = try await store.renameAudioFile(candidate, to: "Wrong"); preconditionFailure("Renamed wrong asset") }
        catch {}
        do { try await store.deleteAudioFiles([candidate]); preconditionFailure("Deleted wrong asset") }
        catch {}
    }
    let foreign = AudioFileItem.root.appendingPathComponent("Other.m4a")
    try AudioFileItem.bytes.write(to: foreign)
    await reject(try .item(foreign))
    await reject(try .item(foreign, as: .document("../Other.m4a")))
    await reject(try .item(item.url, as: .music(9)))
    await reject(try .item(item.url, as: .file(item.name)))
    let destination = docs.appendingPathComponent("Taken.m4a")
    try AudioFileItem.bytes.write(to: destination)
    do { _ = try await store.renameAudioFile(item, to: "taken"); preconditionFailure("Overwrote collision") }
    catch CocoaError.fileWriteFileExists {}
    try files.removeItem(at: destination)
    try files.createSymbolicLink(at: destination, withDestinationURL: foreign)
    for name in ["", ".hidden", "..", "../Escape", "folder/name", "Taken"] {
        do { _ = try await store.renameAudioFile(item, to: name); preconditionFailure("Invalid or occupied name") } catch {}
    }
    try files.removeItem(at: destination)
    for name in ["Score.pdf", "Not audio.m4a"] {
        let invalid = docs.appendingPathComponent(name)
        let data = name.hasSuffix(".pdf") ? AudioFileItem.bytes : Data("not audio".utf8)
        try data.write(to: invalid)
        await reject(try .item(invalid))
        let retained = try Data(contentsOf: invalid)
        precondition(retained == data)
        try files.removeItem(at: invalid)
    }
    try AudioFileItem.bytes.write(to: destination)
    let old = try AudioFileItem.item(destination)
    try files.removeItem(at: destination)
    try files.createSymbolicLink(at: destination, withDestinationURL: foreign)
    await reject(old)
    try files.removeItem(at: destination)
    try AudioFileItem.bytes.write(to: destination)
    await reject(old)
    try files.removeItem(at: destination)
    try await store.dbQueue.write { db in
        try db.execute(sql: """
            CREATE TEMP TRIGGER failRename BEFORE UPDATE OF audioData ON score
            WHEN OLD.title='B' BEGIN SELECT RAISE(ABORT, 'reject'); END
            """)
    }
    do { _ = try await store.renameAudioFile(item, to: "Fail"); preconditionFailure("Rename ignored failed update") }
    catch is DatabaseError {}
    try await store.dbQueue.write { db in
        try db.execute(sql: """
            DROP TRIGGER failRename;
            CREATE TEMP TRIGGER skipRename BEFORE UPDATE OF audioData ON score
            WHEN OLD.title='B' BEGIN SELECT RAISE(IGNORE); END
            """)
    }
    let refreshed = try AudioFileItem.item(item.url)
    do { _ = try await store.renameAudioFile(refreshed, to: "Fail"); preconditionFailure("Skipped a shared link") }
    catch CocoaError.fileWriteUnknown {}
    try await store.dbQueue.write { db in
        try db.execute(sql: "DROP TRIGGER skipRename")
        let rows = try Score.fetchAll(db)
        precondition(rows.allSatisfy { $0.audioTracks.contains(item.id) })
    }
    let bytes = try Data(contentsOf: item.url)
    precondition(bytes == AudioFileItem.bytes)
}
