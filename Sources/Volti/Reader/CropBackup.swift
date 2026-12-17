import Foundation
import GRDB

/// A single undo per score. Keep the geometry out of list observations and
/// identify each generation separately so an old prompt can't consume a new edit.
struct CropBackup: Identifiable, Equatable, Sendable, Decodable, FetchableRecord {
    let id: String
    let scoreID: Int64
    let sha256: String
    let createdAt: Date

    private struct Snapshot: Codable {
        let before: PageAdjustments
        let after: PageAdjustments
    }

    private static let retention: TimeInterval = 7 * 86400

    func daysRemaining(at now: Date = Date()) -> Int {
        let seconds = createdAt.addingTimeInterval(Self.retention).timeIntervalSince(now)
        return Int(ceil(min(Self.retention, max(0, seconds)) / 86400))
    }

    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("crop-recovery") { db in
            try db.create(table: "cropBackup") { t in
                t.primaryKey("scoreID", .integer).references("score", onDelete: .cascade)
                t.column("id", .text).notNull().unique()
                t.column("sha256", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("snapshot", .blob).notNull()
            }
        }
    }

    static func available(_ db: Database, now: Date = Date()) throws -> [Self] {
        try fetchAll(db, sql: """
            SELECT b.id, b.scoreID, b.sha256, b.createdAt FROM cropBackup b
            JOIN score s ON s.id = b.scoreID AND s.sha256 = b.sha256
            WHERE s.deletedAt IS NULL AND s.missingFilename IS NULL AND b.createdAt > ?
            ORDER BY b.createdAt DESC, b.scoreID
            """, arguments: [now.addingTimeInterval(-retention)])
    }

    static func purgeExpired(in db: Database, now: Date) throws {
        try db.execute(sql: "DELETE FROM cropBackup WHERE createdAt <= ?", arguments: [now.addingTimeInterval(-retention)])
    }

    static func save(before: PageAdjustments, after: PageAdjustments, scoreID: Int64, sha256: String, in db: Database) throws {
        guard before != after else { return }
        let payload = try JSONEncoder().encode(Snapshot(before: before, after: after))
        try db.execute(sql: """
            INSERT OR REPLACE INTO cropBackup (scoreID, id, sha256, createdAt, snapshot)
            VALUES (?, ?, ?, ?, ?)
            """, arguments: [scoreID, UUID().uuidString, sha256, Date(), payload])
    }

    func delete(in db: Database) throws {
        try db.execute(sql: "DELETE FROM cropBackup WHERE scoreID = ? AND id = ?", arguments: [scoreID, id])
        guard db.changesCount == 1 else { throw ReaderStorage.Conflict.score }
    }

    /// Undo only fields changed by this edit. Preserve later independent
    /// changes (including a split on a cropped page) and reject conflicts.
    func restore(in db: Database, pageCount: Int, copyID: Int64?) throws {
        guard let data = try Data.fetchOne(db, sql: """
            SELECT snapshot FROM cropBackup WHERE scoreID = ? AND id = ? AND sha256 = ? AND createdAt > ?
            """, arguments: [scoreID, id, sha256, Date().addingTimeInterval(-Self.retention)])
        else { throw ReaderStorage.Conflict.score }
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        let current = try ReaderStorage.Pages(db, scoreID: scoreID)
        if let copyID {
            for var crop in try PageCrop.filter(Column("scoreID") == scoreID).fetchAll(db) {
                crop.scoreID = copyID
                try crop.insert(db)
            }
            for var link in current.links {
                link.id = nil
                link.scoreID = copyID
                try link.insert(db)
            }
            for var button in current.buttons {
                button.id = nil
                button.scoreID = copyID
                try button.insert(db)
            }
        }
        try current.adjustments.applyChanges(from: snapshot.after, to: snapshot.before, scoreID: scoreID,
                                             pages: 0..<pageCount, in: db)
        try delete(in: db)
    }
}
