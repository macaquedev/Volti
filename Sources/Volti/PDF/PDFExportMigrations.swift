import Foundation
import GRDB

/// Preserve the original migration for installed libraries.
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
    /// Retain only verified source boundaries from the old write-back feature.
    /// Never rewrite a library file during migration, even if a clean prefix exists.
    static func detachAnnotations(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("separate-pdf-annotations") { db in
            let triggers = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'trigger' AND name GLOB 'pdfExport_*'
                """)
            for trigger in triggers {
                try db.execute(sql: "DROP TRIGGER \(trigger.quotedDatabaseIdentifier)")
            }
            try db.drop(table: "pdfExportQueue")
            try db.alter(table: "score") { $0.add(column: "legacyPDFLength", .integer) }
            try db.execute(sql: """
                UPDATE score SET legacyPDFLength = (
                    SELECT baseLength FROM pdfExportState
                    WHERE scoreID = score.id AND writtenSHA = score.sha256
                        AND baseLength > 0 AND baseLength < score.fileSize
                )
                """)
            try db.drop(table: "pdfExportState")
        }
    }
}
