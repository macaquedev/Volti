import Foundation
import GRDB

extension ScoreStore {
    static let trashFolder = ".RecentlyDeleted"
    static let trashRetention: TimeInterval = 7 * 24 * 60 * 60

    nonisolated var trashURL: URL { documentsURL.appendingPathComponent(Self.trashFolder, isDirectory: true) }

    func moveToTrash(_ score: Score) throws {
        guard let id = score.id else { return }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: trashURL, withIntermediateDirectories: true)
        let trashedName = "\(id)-\(score.filename)"
        let destination = trashURL.appendingPathComponent(trashedName)
        try? fileManager.removeItem(at: destination)
        let source = fileURL(for: score)
        if fileManager.fileExists(atPath: source.path) {
            try fileManager.moveItem(at: source, to: destination)
        }
        try dbQueue.write { db in
            try DropboxDismissal.remember(score, in: db)
            try db.execute(
                sql: "UPDATE score SET filename = ?, deletedAt = ? WHERE id = ?",
                arguments: ["\(Self.trashFolder)/\(trashedName)", Date(), id])
        }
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

    func save(_ scores: [Score], originals: [Score] = []) throws {
        let previous = Dictionary(originals.compactMap { score in score.id.map { ($0, score) } },
                                  uniquingKeysWith: { first, _ in first })
        try dbQueue.write { db in
            for score in scores {
                if let id = score.id, let original = previous[id] {
                    try score.updateChanges(db, from: original)
                } else {
                    try score.update(db)
                }
            }
        }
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

    /// Copies each PDF into the library as a new score carrying the same metadata.
    func duplicate(_ scores: [Score]) async throws {
        var created: [(source: Score, filename: String)] = []
        for score in scores {
            let destination = uniqueDestination(for: score.filename)
            try FileManager.default.copyItem(at: fileURL(for: score), to: destination)
            created.append((score, destination.lastPathComponent))
        }
        let registered = try await registerImported(filenames: created.map(\.filename))
        let byName = Dictionary(registered.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let copies = created
        try await dbQueue.write { db in
            for (source, filename) in copies {
                guard var copy = byName[filename] else { continue }
                copy.copyMetadata(from: source)
                copy.title = "\(source.title) copy"
                try copy.update(db)
            }
        }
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
