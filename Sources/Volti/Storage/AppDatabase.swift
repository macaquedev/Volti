import Foundation
import GRDB

enum AppDatabase {
    static func makeShared() throws -> DatabaseQueue {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let queue = try DatabaseQueue(path: directory.appendingPathComponent("volti.sqlite").path)
        try migrator.migrate(queue)
        return queue
    }

    static func makeInMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return queue
    }

    /// Append new migrations; never edit a registered one.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1-score") { db in
            try db.create(table: "score") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("filename", .text).notNull().unique()
                t.column("title", .text).notNull()
                t.column("composer", .text)
                t.column("pageCount", .integer).notNull().defaults(to: 0)
                t.column("addedAt", .datetime).notNull()
                t.column("lastOpenedAt", .datetime)
                t.column("lastPage", .integer).notNull().defaults(to: 0)
                t.column("sha256", .text).notNull().indexed()
                t.column("fileSize", .integer).notNull()
                t.column("modifiedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v2-dropbox") { db in
            try db.alter(table: "score") { t in
                t.add(column: "dropboxAccountID", .text)
                t.add(column: "dropboxFileID", .text)
                t.add(column: "dropboxPath", .text)
                t.add(column: "dropboxRev", .text)
                t.add(column: "dropboxContentHash", .text)
                t.add(column: "dropboxRemoteDeleted", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "score_dropboxOrigin", on: "score", columns: ["dropboxAccountID", "dropboxFileID"])
            try db.create(table: "dropbox_sync_config") { t in
                t.primaryKey("accountID", .text)
                t.column("folderPath", .text).notNull()
                t.column("folderDisplay", .text).notNull()
                t.column("includeSubfolders", .boolean).notNull().defaults(to: true)
                t.column("uploadLocalImports", .boolean).notNull().defaults(to: false)
                t.column("cursor", .text)
                t.column("lastSyncedAt", .datetime)
            }
            try db.create(table: "dropbox_remote_file") { t in
                t.column("accountID", .text).notNull()
                t.column("fileID", .text).notNull()
                t.column("pathLower", .text).notNull()
                t.column("pathDisplay", .text).notNull()
                t.column("name", .text).notNull()
                t.column("rev", .text).notNull()
                t.column("size", .integer).notNull()
                t.column("serverModified", .datetime).notNull()
                t.column("contentHash", .text)
                t.primaryKey(["accountID", "fileID"])
            }
            try db.create(table: "dropbox_dismissed") { t in
                t.column("accountID", .text).notNull()
                t.column("fileID", .text).notNull()
                t.primaryKey(["accountID", "fileID"])
            }
        }

        CollectionsMigrations.register(in: &migrator)
        MetadataMigrations.register(in: &migrator)
        ReaderMigrations.register(in: &migrator)
        ImportMigrations.register(in: &migrator)
        PDFExportMigrations.register(in: &migrator)
        UsageMigrations.register(in: &migrator)
        migrator.registerMigration("score-page-numbering") { db in
            try db.alter(table: "score") { $0.add(column: "firstPageNumber", .integer) }
            try db.execute(sql: """
                CREATE TRIGGER pdfExport_page_numbering AFTER UPDATE OF firstPageNumber ON score
                WHEN NEW.deletedAt IS NULL AND NEW.firstPageNumber IS NOT OLD.firstPageNumber
                BEGIN
                    INSERT OR REPLACE INTO pdfExportQueue (scoreID, queuedAt)
                    VALUES (NEW.id, julianday('now') * 86400.0);
                END
                """)
        }

        PDFExportMigrations.detachAnnotations(in: &migrator)
        migrator.registerMigration("score-margin-zoom") { db in
            try db.alter(table: "score") { $0.add(column: "marginZoom", .double).notNull().defaults(to: 1.0) }
        }
        migrator.registerMigration("retain-missing-scores") { db in
            // Missing scores can be recovered indefinitely, even after trash expires.
            try db.alter(table: "score") { $0.add(column: "missingFilename", .text) }
        }
        migrator.registerMigration("forscore-import-baseline") { db in
            try db.create(table: "forScoreImportBaseline") { t in
                t.primaryKey("scoreID", .integer).references("score", onDelete: .cascade)
                t.column("digest", .text).notNull()
            }
        }
        migrator.registerMigration("score-file-identity") { db in
            try db.alter(table: "score") { t in
                t.add(column: "fileIdentity", .text)
                t.add(column: "fileChange", .text)
            }
        }
        ReaderMigrations.markOrientation(in: &migrator)
        CropBackup.register(in: &migrator)
        ReflowSnapshot.register(in: &migrator)
        MIDIStorage.register(in: &migrator)
        ScoreNote.register(in: &migrator)
        MetadataMigrations.registerAudio(in: &migrator)
        ScoreLibrary.register(in: &migrator)
        BookmarkStorage.register(in: &migrator)
        ScoreNote.registerBookmarkRecovery(in: &migrator)
        ReaderMigrations.halfTurnGuides(in: &migrator)
        migrator.registerMigration("score-pitch-setting") { db in
            try db.alter(table: "score") { $0.add(column: "pitchSetting", .text) }
        }
        return migrator
    }
}
