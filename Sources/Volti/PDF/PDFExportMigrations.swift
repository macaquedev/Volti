import Foundation
import GRDB

/// Triggers queue a score whenever its annotations or PDF-visible metadata change, whoever
/// changes them (editor, importer, read-back), so the PDF writer never misses an edit.
enum PDFExportMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("pdf-annotation-export") { db in
            try db.create(table: "pdfExportQueue") { t in
                t.primaryKey("scoreID", .integer)
                t.column("queuedAt", .double).notNull()
            }
            try db.create(table: "pdfExportState") { t in
                t.primaryKey("scoreID", .integer).references("score", onDelete: .cascade)
                t.column("baseLength", .integer).notNull()
                t.column("writtenSHA", .text).notNull()
                t.column("fingerprints", .text).notNull()
                t.column("layerVisibility", .text).notNull()
                t.column("writtenAt", .datetime).notNull()
            }
            let enqueue = "INSERT OR REPLACE INTO pdfExportQueue (scoreID, queuedAt) "
            let now = "julianday('now') * 86400.0"
            for event in ["INSERT", "UPDATE", "DELETE"] {
                let row = event == "DELETE" ? "OLD" : "NEW"
                try db.execute(sql: """
                    CREATE TRIGGER pdfExport_annotationLayer_\(event.lowercased()) AFTER \(event) ON annotationLayer
                    BEGIN \(enqueue) SELECT \(row).scoreID, \(now) WHERE EXISTS (SELECT 1 FROM score WHERE id = \(row).scoreID); END
                    """)
                for table in ["annotationDrawing", "annotationImage", "annotationMark"] {
                    try db.execute(sql: """
                        CREATE TRIGGER pdfExport_\(table)_\(event.lowercased()) AFTER \(event) ON \(table)
                        BEGIN \(enqueue) SELECT scoreID, \(now) FROM annotationLayer
                        WHERE id = \(row).layerID AND EXISTS (SELECT 1 FROM score WHERE score.id = annotationLayer.scoreID); END
                        """)
                }
            }
            try db.execute(sql: """
                CREATE TRIGGER pdfExport_score_metadata AFTER UPDATE OF title, composer, tags, genres ON score
                WHEN NEW.deletedAt IS NULL
                BEGIN \(enqueue) VALUES (NEW.id, \(now)); END
                """)
        }
    }
}

struct PDFExportState: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "pdfExportState"

    var scoreID: Int64
    /// Bytes of the file before Volti's update section: the part a rewrite keeps.
    var baseLength: Int64
    var writtenSHA: String
    /// `/NM` of each written annotation → a fingerprint of the content it came from (JSON).
    var fingerprints: String
    /// Layer ID → visibility as written (JSON).
    var layerVisibility: String
    var writtenAt: Date

    var fingerprintMap: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(fingerprints.utf8))) ?? [:]
    }

    var visibilityMap: [Int64: Bool] {
        let decoded = (try? JSONDecoder().decode([String: Bool].self, from: Data(layerVisibility.utf8))) ?? [:]
        return Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in Int64(key).map { ($0, value) } })
    }

    static func json(_ fingerprints: [String: String]) -> String {
        (try? JSONEncoder().encode(fingerprints)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func json(_ visibility: [Int64: Bool]) -> String {
        let keyed = Dictionary(uniqueKeysWithValues: visibility.map { (String($0.key), $0.value) })
        return (try? JSONEncoder().encode(keyed)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
