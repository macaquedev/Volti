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
            try pdfSource(for: score).verify(digest: FileHash.sha256(of: source.file.url))
            return source
        }
        try await scanner.trash(sources, count: scores.count, in: self)
    }

    func restoreFromTrash(_ score: Score) throws {
        guard let id = score.id, score.isDeleted else { return }
        let trashedName = (score.filename as NSString).lastPathComponent
        let originalName = trashedName.hasPrefix("\(id)-") ? String(trashedName.dropFirst("\(id)-".count)) : trashedName
        let destination = uniqueDestination(for: originalName)
        try FileManager.default.moveItem(at: fileURL(for: score), to: destination)
        let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let modified = attributes?[.modificationDate] as? Date ?? score.modifiedAt
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE score SET filename = ?, deletedAt = NULL, modifiedAt = ? WHERE id = ?",
                arguments: [destination.lastPathComponent, modified, id])
        }
    }

    func deletePermanently(_ scores: [Score]) throws {
        for score in scores { try delete(score) }
    }

    func purgeExpiredTrash(now: Date = Date()) throws {
        let cutoff = now.addingTimeInterval(-Self.trashRetention)
        let expired = try dbQueue.read { db in
            try Score.filter(Column("deletedAt") != nil && Column("deletedAt") < cutoff).fetchAll(db)
        }
        try deletePermanently(expired)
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

private extension ScoreScanner {
    // Keep directory enumeration out of the interval between a move and its
    // possible reversal. A scan already in progress retries on changed rows.
    func trash(_ sources: [CopySource], count: Int, in store: ScoreStore) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: store.trashURL, withIntermediateDirectories: true)
        var moved: [(original: URL, trash: URL)] = []
        do {
            try store.dbQueue.write { db in
                let current = try sources.map { try $0.current(in: db, store: store) }
                let now = Date()
                for score in current.prefix(count) {
                    try Task.checkCancellation()
                    guard let id = score.id else { throw CocoaError(.fileReadUnknown) }
                    let name = "\(id)-\(score.filename)"
                    let original = store.fileURL(for: score)
                    let trash = store.trashURL.appendingPathComponent(name)
                    // A previous interrupted operation may already own this path.
                    // Never unlink a colliding item or adopt it as this deletion.
                    try manager.moveItem(at: original, to: trash)
                    moved.append((original, trash))
                    try DropboxDismissal.remember(score, in: db)
                    try db.execute(
                        sql: "UPDATE score SET filename = ?, deletedAt = ? WHERE id = ?",
                        arguments: ["\(ScoreStore.trashFolder)/\(name)", now, id])
                    guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
                }
                try Task.checkCancellation()
            }
        } catch {
            // A deferred constraint can fail at COMMIT, after every move.
            var unrestored: [String] = []
            for entry in moved.reversed() {
                do { try manager.moveItem(at: entry.trash, to: entry.original) }
                catch { unrestored.append(entry.trash.lastPathComponent) }
            }
            if !unrestored.isEmpty {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Could not restore files from \(ScoreStore.trashFolder): \(unrestored.joined(separator: ", "))",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw error
        }
    }
}
