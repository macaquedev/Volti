import Foundation
import GRDB

extension Set where Element == ScoreTrack {
    /// File protection includes case variants in the same directory.
    /// Link and unlink operations still require exact track identity.
    func containsFileAlias(of track: ScoreTrack) -> Bool {
        contains { $0.aliases(track) }
    }
}

extension ScoreTrack {
    func aliases(_ other: ScoreTrack) -> Bool {
        switch (self, other) {
        case let (.file(a), .file(b)), let (.document(a), .document(b)):
            return a.caseInsensitiveCompare(b) == .orderedSame
        default: return false
        }
    }

    // Missing and recently deleted scores can return. Their links must also
    // protect recordings and follow any shared file renamed in Documents.
    static func references(
        in db: Database, visit: (Int64, [ScoreTrack]) -> Void = { _, _ in }
    ) throws -> Set<ScoreTrack> {
        var references = Set<ScoreTrack>()
        let rows = try Row.fetchCursor(db, sql: "SELECT id, audioData FROM score WHERE audioData IS NOT NULL")
        while let row = try rows.next() {
            let tracks = try decode(row["audioData"])
            references.formUnion(tracks)
            visit(row["id"], tracks)
        }
        return references
    }

    /// Validate all links before moving a file. Keep only affected rows for
    /// the writes so we can finish reading the table before changing it.
    static func replace<Result>(
        _ old: ScoreTrack, with replacement: ScoreTrack?, in db: Database,
        movingFile: (Set<ScoreTrack>) throws -> Result = { _ in }
    ) throws -> Result {
        guard db.isInsideTransaction else { throw CocoaError(.fileWriteUnknown) }
        var affected: [(Int64, [ScoreTrack])] = []
        let references = try references(in: db) { id, tracks in
            if tracks.contains(old) { affected.append((id, tracks)) }
        }
        let result = try movingFile(references)
        for (id, tracks) in affected {
            let updated = tracks.replacingTrack(old, with: replacement)
            try write(updated, to: id, in: db)
            if let replacement, !tracks.contains(replacement) {
                db.afterNextTransaction { _ in
                    LinkedTrackKey.moveSettings(scoreID: id, from: old, to: replacement)
                }
            }
        }
        return result
    }

    fileprivate static func write(_ tracks: [Self], to id: Int64, in db: Database) throws {
        try validate(tracks)
        let data = try encode(tracks)
        try db.execute(sql: "UPDATE score SET audioData = ? WHERE id = ?", arguments: [data, id])
        guard db.changesCount == 1 else { throw conflict }
    }

    static var conflict: CocoaError {
        CocoaError(.fileWriteUnknown, userInfo: [
            NSLocalizedDescriptionKey: "Audio links changed. Reopen the score to see the latest tracks."
        ])
    }
}

extension ScoreStore {
    func audioReferences() async throws -> Set<ScoreTrack> {
        try await dbQueue.read { try ScoreTrack.references(in: $0) }
    }

    func linkAudio(_ file: DiskFile, linked: Bool, to score: Score) throws {
        try dbQueue.write { db in
            let live = try score.currentDocument(in: db)
            guard let id = live.id, live.audioData == score.audioData else { throw ScoreTrack.conflict }
            var tracks = try ScoreTrack.decode(live.audioData)
            let recording = ScoreTrack.file(file.name)
            guard tracks.contains(recording) != linked else { return }
            if linked {
                guard try DiskFile(url: file.url) == file else { throw CocoaError(.fileReadUnknown) }
                tracks.append(recording)
            } else {
                tracks.removeAll { $0 == recording }
            }
            try ScoreTrack.write(tracks, to: id, in: db)
        }
    }

    func deleteRecording(_ recording: DiskFile, in directory: URL) throws {
        let url = recording.url
        guard url.isFileURL, url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL
        else { throw CocoaError(.fileWriteInvalidFileName) }
        try dbQueue.writeWithoutTransaction { db in
            let references = try ScoreTrack.references(in: db)
            guard !references.containsFileAlias(of: .file(recording.name)) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "This recording is linked to a score."
                ])
            }
            guard try DiskFile(url: url) == recording else { throw CocoaError(.fileReadUnknown) }
            try FileManager.default.removeItem(at: url)
        }
    }
}
