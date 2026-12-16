import GRDB

func checkPDFMigrations() throws {
    for installed in [false, true] {
        let queue = try DatabaseQueue()
        var migrator = DatabaseMigrator()
        migrator.registerMigration("fixture") { db in
            try db.execute(sql: """
                CREATE TABLE score(id INTEGER PRIMARY KEY, sha256 TEXT, fileSize INTEGER, title TEXT,
                    composer TEXT, tags TEXT, genres TEXT, deletedAt DATETIME);
                CREATE TABLE annotationLayer(id INTEGER PRIMARY KEY, scoreID INTEGER, name TEXT);
                CREATE TABLE annotationDrawing(layerID INTEGER, data BLOB);
                CREATE TABLE annotationImage(layerID INTEGER, data BLOB);
                CREATE TABLE annotationMark(layerID INTEGER, content TEXT);
                """)
        }
        PDFExportMigrations.register(in: &migrator)
        // This trigger is registered separately in AppDatabase, after the original export migration.
        migrator.registerMigration("score-page-numbering") { db in
            try db.execute(sql: """
                ALTER TABLE score ADD COLUMN firstPageNumber INTEGER;
                CREATE TRIGGER pdfExport_page_numbering AFTER UPDATE OF firstPageNumber ON score
                WHEN NEW.deletedAt IS NULL AND NEW.firstPageNumber IS NOT OLD.firstPageNumber
                BEGIN
                    INSERT OR REPLACE INTO pdfExportQueue (scoreID, queuedAt)
                    VALUES (NEW.id, julianday('now') * 86400.0);
                END;
                """)
        }

        if installed {
            try migrator.migrate(queue)
            try queue.write { db in
                try db.execute(sql: """
                    INSERT INTO score(id, sha256, fileSize) VALUES
                        (1, 'same', 100), (2, 'external', 100), (3, 'same', 100), (4, 'same', 100),
                        (5, 'same', 100), (6, 'same', 100), (7, 'same', 100), (8, 'same', 100);
                    INSERT INTO pdfExportState VALUES
                        (1, 75, 'same', '{}', '{}', CURRENT_TIMESTAMP),
                        (2, 75, 'previous', '{}', '{}', CURRENT_TIMESTAMP),
                        (3, 0, 'same', '{}', '{}', CURRENT_TIMESTAMP),
                        (4, -1, 'same', '{}', '{}', CURRENT_TIMESTAMP),
                        (5, 100, 'same', '{}', '{}', CURRENT_TIMESTAMP),
                        (6, 101, 'same', '{}', '{}', CURRENT_TIMESTAMP),
                        (7, 99, 'same', '{}', '{}', CURRENT_TIMESTAMP);
                    INSERT INTO annotationLayer VALUES (11, 1, 'Pencil');
                    INSERT INTO annotationDrawing VALUES (11, X'0123');
                    INSERT INTO annotationImage VALUES (11, X'4567');
                    INSERT INTO annotationMark VALUES (11, 'Hold');
                    UPDATE score SET firstPageNumber = 5 WHERE id = 8;
                    """)
                let queued = try Int.fetchAll(db, sql: "SELECT scoreID FROM pdfExportQueue ORDER BY scoreID")
                precondition(queued == [1, 8], "Fixture must exercise both annotation and page-number triggers")
            }
        }

        PDFExportMigrations.detachAnnotations(in: &migrator)
        try migrator.migrate(queue)
        try queue.write { db in
            let remaining = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'trigger'
                    OR name IN ('pdfExportQueue', 'pdfExportState')
                """)
            precondition(remaining.isEmpty, "Unexpected export schema: \(remaining)")
            let lengths = try Optional<Int>.fetchAll(db, sql: "SELECT legacyPDFLength FROM score ORDER BY id")
            if installed {
                precondition(lengths == [75, nil, nil, nil, nil, nil, 99, nil])
                let preserved = try Int.fetchOne(db, sql: """
                    SELECT COUNT(*) FROM annotationLayer l
                    JOIN annotationDrawing d ON l.id = d.layerID
                    JOIN annotationImage i ON l.id = i.layerID
                    JOIN annotationMark m ON l.id = m.layerID
                    WHERE l.scoreID = 1 AND l.name = 'Pencil' AND d.data = X'0123'
                        AND i.data = X'4567' AND m.content = 'Hold'
                    """)
                precondition(preserved == 1)
            } else {
                precondition(lengths.isEmpty)
            }
            try db.execute(sql: """
                INSERT INTO score(id, sha256, fileSize) VALUES (9, 'new', 120);
                UPDATE score SET firstPageNumber = 3, title = 'New title', composer = 'Composer',
                    tags = 'Tag', genres = 'Genre' WHERE id = 9;
                INSERT INTO annotationLayer VALUES (12, 9, 'Notes');
                INSERT INTO annotationDrawing VALUES (12, X'AB');
                INSERT INTO annotationImage VALUES (12, X'CD');
                INSERT INTO annotationMark VALUES (12, 'First');
                UPDATE annotationMark SET content = 'Second' WHERE layerID = 12;
                DELETE FROM annotationImage WHERE layerID = 12;
                """)
        }
        try migrator.migrate(queue)
        try queue.read { db in
            let result = try String.fetchOne(db, sql: """
                SELECT content FROM annotationMark JOIN annotationLayer l ON l.id = layerID
                JOIN score s ON s.id = l.scoreID
                WHERE s.id = 9 AND firstPageNumber = 3 AND title = 'New title'
                    AND legacyPDFLength IS NULL AND sha256 = 'new' AND fileSize = 120
                """)
            precondition(result == "Second")
        }
        print("PASS: \(installed ? "upgraded" : "new") library PDF migration, export cleanup and local editing")
    }
}
