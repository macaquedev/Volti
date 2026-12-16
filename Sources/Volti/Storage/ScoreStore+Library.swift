import Foundation
import GRDB

extension ScoreStore {
    static let trashFolder = ".RecentlyDeleted"
    static let trashRetention: TimeInterval = 7 * 24 * 60 * 60

    nonisolated var trashURL: URL { documentsURL.appendingPathComponent(Self.trashFolder, isDirectory: true) }

    func moveToTrash(_ score: Score) async throws {
        try await moveToTrash([score])
    }

    /// For a merge, also verify the published result before deleting any sources.
    func moveToTrash(_ scores: [Score], preserving result: Score? = nil) async throws {
        let files = scores + (result.map { [$0] } ?? [])
        guard result == nil || scores.count > 1, Set(files.compactMap(\.id)).count == files.count else {
            throw CocoaError(.fileReadUnknown)
        }
        guard !scores.isEmpty else { return }
        let sources = try files.map { score in
            try Task.checkCancellation()
            let source = try CopySource(score, store: self, offset: 0)
            try verifyBytes(of: score, file: source.file)
            return source
        }
        try await scanner.trash(sources, count: scores.count, in: self)
    }

    func restoreFromTrash(_ score: Score) async throws {
        try await scanner.movingFiles(in: self) { db, move in
            let name = try Self.trashName(score, in: db)
            let source = try self.verifiedURL(score)
            let reserved = try Score.reservedFilenames(in: db)
            let destination = self.uniqueDestination(for: name, reserving: reserved)
            try move(source, destination)
            let file = try DiskFile(url: destination)
            try db.execute(
                sql: """
                    UPDATE score SET filename = ?, deletedAt = NULL, modifiedAt = ?,
                        fileIdentity = ?, fileChange = ? WHERE id = ?
                    """,
                arguments: [file.name, file.modified, file.identity, file.change, score.id])
            guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// Require the exact trash generation. An earlier alert may still contain
    /// the same ID and filename after a restore and a subsequent deletion.
    private static func trashName(_ score: Score, in db: Database) throws -> String {
        guard let id = score.id, let deleted = score.deletedAt,
              let current = try Score.fetchOne(db, key: id), current.deletedAt == deleted,
              current.filename == score.filename, current.sha256 == score.sha256,
              current.legacyPDFLength == score.legacyPDFLength, current.missingFilename == nil else { throw CocoaError(.fileReadUnknown) }
        let prefix = "\(trashFolder)/\(id)-"
        let name = String(score.filename.dropFirst(prefix.count))
        guard score.filename.hasPrefix(prefix), name == (name as NSString).lastPathComponent,
              (name as NSString).pathExtension.lowercased() == "pdf" else { throw CocoaError(.fileReadUnknown) }
        return name
    }

    private nonisolated func verifiedURL(_ score: Score) throws -> URL {
        let file = try DiskFile(url: fileURL(for: score))
        try verifyBytes(of: score, file: file)
        return file.url
    }

    nonisolated func verifyBytes(of score: Score, file: DiskFile) throws {
        try pdfSource(for: score).verify(digest: FileHash.sha256(of: file.url))
        guard try DiskFile(url: file.url) == file else { throw CocoaError(.fileReadUnknown) }
    }

    func delete(_ score: Score) async throws {
        try await permanentlyRemove(score) { db in
            _ = try Self.trashName(score, in: db)
        }
    }

    /// Stage the file under a unique hidden name. A database failure must
    /// leave both the original bytes and all dependent records recoverable.
    func permanentlyRemove(_ score: Score, validate: @Sendable (Database) throws -> Void) async throws {
        let staged = documentsURL.appendingPathComponent(".purge-\(UUID().uuidString)")
        try await scanner.movingFiles(in: self) { db, move in
            try validate(db)
            try move(self.verifiedURL(score), staged)
            try DropboxDismissal.remember(score, in: db)
            guard try score.delete(db) else { throw CocoaError(.fileWriteUnknown) }
        }
        try FileManager.default.removeItem(at: staged)
    }

    func deletePermanently(_ scores: [Score]) async throws {
        for score in scores { try await delete(score) }
    }

    func purgeExpiredTrash(now: Date = Date()) async throws {
        let cutoff = now.addingTimeInterval(-Self.trashRetention)
        let expired = try await dbQueue.read { db in
            try Score.filter(Column("deletedAt") != nil && Column("deletedAt") < cutoff).fetchAll(db)
        }
        var failure: Error?
        for score in expired {
            try Task.checkCancellation()
            do { try await delete(score) }
            catch { failure = error }
        }
        if let failure { throw failure }
    }

    func linkAudio(_ name: String?, to id: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET audioFilename = ? WHERE id = ?", arguments: [name, id])
        }
    }

    func updateTempo(_ tempo: Int, for scoreID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET tempo = ? WHERE id = ? AND tempo IS NOT ?",
                           arguments: [tempo, scoreID, tempo])
        }
    }

    func setFirstPageNumber(_ number: Int, for id: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET firstPageNumber = ? WHERE id = ? AND deletedAt IS NULL",
                           arguments: [number, id])
        }
    }

    func save(_ scores: [Score], originals: [Score]) throws {
        try dbQueue.write { try Score.saveMetadata(scores, originals: originals, in: $0) }
    }

    func toggleFlag(scoreID: Int64, page: Int) throws {
        try dbQueue.write { db in
            let existing = try PageFlag.filter(Column("scoreID") == scoreID && Column("page") == page).fetchOne(db)
            if let existing {
                _ = try existing.delete(db)
            } else {
                var flag = PageFlag(id: nil, scoreID: scoreID, page: page, createdAt: Date())
                try flag.insert(db)
            }
        }
    }

    func deleteFlags(ids: [Int64]) throws {
        try dbQueue.write { db in _ = try PageFlag.deleteAll(db, keys: ids) }
    }
}

extension Score {
    static func reservedFilenames(in db: Database) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: """
            SELECT COALESCE(missingFilename, filename) FROM score WHERE deletedAt IS NULL
            """))
    }

    mutating func copyMetadata(from other: Score) {
        title = other.title
        composer = other.composer
        genres = other.genres
        tags = other.tags
        labels = other.labels
        reference = other.reference
        rating = other.rating
        difficulty = other.difficulty
        durationSeconds = other.durationSeconds
        tempo = other.tempo
        musicalKey = other.musicalKey
        firstPageNumber = other.firstPageNumber
    }
}

extension ScoreScanner {
    // Keep directory enumeration out of the interval between a move and its
    // possible reversal. A scan already in progress retries on changed rows.
    func trash(_ sources: [CopySource], count: Int, in store: ScoreStore) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: store.trashURL, withIntermediateDirectories: true)
        try movingFiles(in: store) { db, move in
            let current = try sources.map { try $0.current(in: db, store: store) }
            let now = Date()
            for score in current.prefix(count) {
                guard let id = score.id else { throw CocoaError(.fileReadUnknown) }
                let name = "\(id)-\(score.filename)"
                try move(store.fileURL(for: score), store.trashURL.appendingPathComponent(name))
                try DropboxDismissal.remember(score, in: db)
                try db.execute(
                    sql: "UPDATE score SET filename = ?, deletedAt = ? WHERE id = ?",
                    arguments: ["\(ScoreStore.trashFolder)/\(name)", now, id])
                guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    func movingFiles<T: Sendable>(
        in store: ScoreStore, _ body: @Sendable (Database, (URL, URL) throws -> Void) throws -> T
    ) throws -> T {
        var moved: [(original: URL, destination: URL)] = []
        let manager = FileManager.default
        do {
            return try store.dbQueue.write { db in
                let result = try body(db) { original, destination in
                    try Task.checkCancellation()
                    try manager.moveItem(at: original, to: destination)
                    moved.append((original, destination))
                }
                try Task.checkCancellation()
                return result
            }
        } catch {
            // A deferred constraint can fail at COMMIT, after every move.
            var unrestored: [String] = []
            for entry in moved.reversed() {
                do { try manager.moveItem(at: entry.destination, to: entry.original) }
                catch { unrestored.append(entry.destination.lastPathComponent) }
            }
            if !unrestored.isEmpty {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Could not reverse file moves for: \(unrestored.joined(separator: ", "))",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw error
        }
    }
}
