import Foundation
import GRDB

extension ReflowSnapshot {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("reflow-zones") { db in
            try db.create(table: "reflowZones") { t in
                t.column("scoreID", .integer).notNull().references("score", onDelete: .cascade)
                t.column("sha256", .text).notNull()
                t.column("revision", .text).notNull()
                t.column("zones", .blob).notNull()
                t.primaryKey(["scoreID", "sha256"])
            }
        }
    }

    fileprivate static func read(_ db: Database, document: AnnotationDocument) throws -> Self {
        try Task.checkCancellation()
        let pages = try ReaderStorage.pages(in: db, scoreID: document.scoreID, sha256: document.sha256,
                                            addedAt: document.addedAt)
        let row = try Row.fetchOne(db, sql: """
            SELECT revision, zones FROM reflowZones WHERE scoreID = ? AND sha256 = ?
            """, arguments: [document.scoreID, document.sha256])
        let zones = try row.map { try JSONDecoder().decode([Int: [CGRect]].self, from: $0["zones"]) } ?? [:]
        let snapshot = Self(document: document, pageCount: pages.count,
                            revision: row?["revision"], zones: zones)
        try snapshot.validate()
        return snapshot
    }
}

extension ScoreStore {
    func loadReflow(for document: AnnotationDocument) async throws -> ReflowSnapshot {
        try await dbQueue.read { db in
            try ReflowSnapshot.read(db, document: document)
        }
    }

    func saveReflow(zones: [Int: [CGRect]], replacing baseline: ReflowSnapshot) async throws -> ReflowSnapshot {
        try await dbQueue.write { db in
            // An empty baseline can look identical on a restored
            // score. Always revalidate the generation opened by the reader.
            let document = baseline.document
            let current = try ReflowSnapshot.read(db, document: document)
            guard current == baseline else { throw ReflowSnapshot.Failure.changed }

            // Keep a generation even after Reset so a window opened before an
            // edit and reset cannot silently publish a stale draft.
            let revision = UUID().uuidString
            let saved = ReflowSnapshot(document: document, pageCount: current.pageCount,
                                       revision: revision, zones: zones)
            try saved.validate()
            guard current.zones != zones else { return current }
            let data = try JSONEncoder().encode(zones)
            try Task.checkCancellation()
            try db.execute(sql: """
                INSERT INTO reflowZones (scoreID, sha256, revision, zones) VALUES (?, ?, ?, ?)
                ON CONFLICT(scoreID, sha256) DO UPDATE SET revision = excluded.revision, zones = excluded.zones
                """, arguments: [document.scoreID, document.sha256, revision, data])
            return saved
        }
    }
}
