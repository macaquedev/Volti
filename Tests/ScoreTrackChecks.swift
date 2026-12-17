import Foundation
import GRDB

func checkScoreTracks() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    let queue = try DatabaseQueue()
    let migrator = AppDatabase.migrator
    try migrator.migrate(queue, upTo: "score-page-notes")
    let data = fixturePDF("A", pages: 1)
    try data.write(to: base.appendingPathComponent("A.pdf"))
    let old = "♯-Recording 1.m4a"
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(filename, title, pageCount, addedAt, sha256, fileSize, modifiedAt, audioFilename)
            VALUES ('A.pdf', 'A', 1, CURRENT_TIMESTAMP, ?, ?, CURRENT_TIMESTAMP, ?)
            """, arguments: [FileHash.sha256(of: data), data.count, old])
    }
    try migrator.migrate(queue)
    let store = ScoreStore(dbQueue: queue, documentsURL: base)
    let first = try await queue.read { db in try Score.fetchOne(db)! }
    precondition(first.audioTracks == [.file(old)])
    let order: [ScoreTrack] = [.music(UInt64.max), .document("Study.m4a"), .file(old)]
    var edit = first
    edit.audioTracks = order
    let saved = try await store.save([edit], originals: [first])[0]
    precondition(saved.audioTracks == order)
    var title = first
    title.title = "New"
    let renamed = try await store.save([title], originals: [first])[0]
    precondition(renamed.filename == "New.pdf" && renamed.audioTracks == order)
    var midi = first
    midi.midi = ScoreMIDI(open: MIDICommand(kind: .program))
    let current = try await store.save([midi], originals: [first])[0]
    precondition(current.audioTracks == order && current.midi == midi.midi)
    var stale = first
    stale.audioTracks = []
    do { _ = try await store.save([stale], originals: [first]); preconditionFailure("Lost newer audio") }
    catch CocoaError.fileWriteUnknown {}
    try await checkRecordingLinks(current, in: store)
    try await checkSharedTracks(in: store)
    try await checkTrackCollisions()
    print("PASS: audio migration, multi-source order, metadata isolation, recording protection, clone and hidden references")
}

private func checkRecordingLinks(_ score: Score, in store: ScoreStore) async throws {
    let references = try await store.audioReferences()
    let alias = "♯-Recording 1.M4A"
    precondition(!references.contains(.file(alias)) && references.containsFileAlias(of: .file(alias)))
    precondition(references.containsFileAlias(of: .document("STUDY.m4a")))
    precondition(!references.containsFileAlias(of: .file("Study.m4a")))
    precondition(!references.containsFileAlias(of: .document(alias)))
    precondition(!references.containsFileAlias(of: .music(UInt64.max)))

    let aliasURL = store.documentsURL.appendingPathComponent(alias)
    try Data([0]).write(to: aliasURL)
    let variant = try DiskFile(url: aliasURL)
    try await store.linkAudio(variant, linked: false, to: score)
    do { try await store.deleteRecording(variant, in: store.documentsURL); preconditionFailure("Lost case alias") }
    catch CocoaError.fileWriteUnknown {}
    try FileManager.default.removeItem(at: aliasURL)

    let name = "Recording 2.m4a"
    let root = store.documentsURL
    let url = root.appendingPathComponent(name)
    try Data([0, 1]).write(to: url)
    let recording = try DiskFile(url: url)
    try await store.linkAudio(recording, linked: true, to: score)
    let linked = try await store.dbQueue.read { db in try Score.fetchOne(db, key: score.id)! }
    precondition(linked.audioTracks == score.audioTracks + [.file(name)])
    do { try await store.deleteRecording(recording, in: root); preconditionFailure("Removed a linked recording") }
    catch CocoaError.fileWriteUnknown {}
    do { try await store.linkAudio(recording, linked: false, to: score); preconditionFailure("Accepted stale unlink") }
    catch CocoaError.fileWriteUnknown {}
    do { try ScoreTrack.validate([.file("../Other")]); preconditionFailure("Accepted path") }
    catch CocoaError.fileReadCorruptFile {}
    try await store.linkAudio(recording, linked: false, to: linked)
    let clean = try await store.dbQueue.read { db in try Score.fetchOne(db, key: score.id)! }
    precondition(clean.audioTracks == score.audioTracks)
    // The same URL can be replaced while a recordings popover is open.
    try Data([2, 3, 4]).write(to: url, options: .atomic)
    do { try await store.linkAudio(recording, linked: true, to: clean); preconditionFailure("Linked a replacement") }
    catch CocoaError.fileReadUnknown {}
    do { try await store.deleteRecording(recording, in: root); preconditionFailure("Deleted a replacement") }
    catch CocoaError.fileReadUnknown {}
    let replacement = try DiskFile(url: url)
    var staleOwner = clean
    staleOwner.sha256 += "-stale"
    do { try await store.linkAudio(replacement, linked: true, to: staleOwner); preconditionFailure("Changed owner") }
    catch CocoaError.fileReadUnknown {}
    try await store.deleteRecording(replacement, in: root)
    precondition(!FileManager.default.fileExists(atPath: url.path))
}

private func checkSharedTracks(in store: ScoreStore) async throws {
    let dbQueue = store.dbQueue
    let score = try await dbQueue.read { db in try Score.fetchOne(db)! }
    try await store.duplicate([score])
    let clone = try await dbQueue.read { db in try Score.order(Column("id").desc).fetchOne(db)! }
    precondition(clone.sha256 == score.sha256 && clone.audioTracks == score.audioTracks)
    var edit = clone
    edit.audioTracks = [.file("Other.m4a"), .document("Study.m4a")]
    try await store.save([edit], originals: [clone])
    try await dbQueue.write { db in
        try db.execute(sql: "UPDATE score SET deletedAt = CURRENT_TIMESTAMP WHERE id = ?", arguments: [score.id])
        try db.execute(sql: "UPDATE score SET missingFilename = filename WHERE id = ?", arguments: [clone.id])
    }
    let links = try await store.audioReferences()
    precondition(links == Set(score.audioTracks + edit.audioTracks))
    for name in ["♯-Recording 1.m4a", "Other.m4a"] {
        let url = store.documentsURL.appendingPathComponent(name)
        try Data([1]).write(to: url)
        do { try await store.deleteRecording(DiskFile(url: url), in: store.documentsURL); preconditionFailure("Lost hidden recording") }
        catch CocoaError.fileWriteUnknown {}
        precondition(FileManager.default.fileExists(atPath: url.path))
    }
    try await dbQueue.write { db in
        try ScoreTrack.replace(.document("Study.m4a"), with: .document("Song.m4a"), in: db)
    }
    try await dbQueue.read { db in
        let rows = try Score.order(Column("id")).fetchAll(db)
        precondition(rows[0].audioTracks == [.music(UInt64.max), .document("Song.m4a"), .file("♯-Recording 1.m4a")])
        precondition(rows[1].audioTracks == [.file("Other.m4a"), .document("Song.m4a")])
    }
    try await dbQueue.write { db in
        try ScoreTrack.replace(.document("Song.m4a"), with: nil, in: db)
        try db.execute(sql: "UPDATE score SET audioData = X'FF' WHERE id = ?", arguments: [clone.id])
    }
    do { _ = try await store.audioReferences(); preconditionFailure("Ignored unknown audio references") }
    catch is DecodingError {}
    let current = try await dbQueue.read { db in try Score.fetchOne(db, key: score.id)! }
    precondition(current.audioTracks == [.music(UInt64.max), .file("♯-Recording 1.m4a")])
}

private func checkTrackCollisions() async throws {
    let old = ScoreTrack.document("Old.m4a")
    let new = ScoreTrack.document("New.m4a")
    let other = ScoreTrack.music(4)
    let original = [old, other, new]
    precondition(original.replacingTrack(old, with: new) == [other, new])
    precondition(original.replacingTrack(new, with: old) == [old, other])
    precondition(original.replacingTrack(other, with: nil) == [old, new])
    precondition(original.remappingTracks([old: new, new: old], removing: [other]) == [new, old])
    precondition(original.remappingTracks([old: new, other: new]) == [new])

    let queue = try AppDatabase.makeInMemory()
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(filename, title, addedAt, sha256, fileSize, modifiedAt, audioData)
            VALUES ('A.pdf','A',CURRENT_TIMESTAMP,'a',1,CURRENT_TIMESTAMP,?),
                   ('B.pdf','B',CURRENT_TIMESTAMP,'b',1,CURRENT_TIMESTAMP,?)
            """, arguments: [try ScoreTrack.encode(original), try ScoreTrack.encode([other])])
        var reads = 0
        db.trace { event in
            if case let .statement(statement) = event, statement.sql.hasPrefix("SELECT") { reads += 1 }
        }
        defer { db.trace(options: []) }
        try ScoreTrack.replace(old, with: new, in: db) { references in
            precondition(references == Set(original))
        }
        precondition(reads == 1, "Expected one audio reference scan")
    }
    try await queue.read { db in
        let rows = try Score.order(Column("id")).fetchAll(db)
        precondition(rows.map(\.audioTracks) == [[other, new], [other]])
    }
}
