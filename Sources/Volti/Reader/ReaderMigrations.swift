import GRDB

enum ReaderMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("reader-annotations") { db in
            try db.create(table: "annotationLayer") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("page", .integer)
                t.column("name", .text).notNull()
                t.column("position", .integer).notNull().defaults(to: 0)
                t.column("isVisible", .boolean).notNull().defaults(to: true)
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "annotationDrawing") { t in
                t.column("layerID", .integer).notNull().references("annotationLayer", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("data", .blob).notNull()
                t.primaryKey(["layerID", "page"])
            }
            try db.create(table: "annotationMark") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("layerID", .integer).notNull().indexed().references("annotationLayer", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("kind", .text).notNull()
                t.column("content", .text).notNull()
                t.column("x", .double).notNull()
                t.column("y", .double).notNull()
                t.column("size", .double).notNull()
                t.column("colour", .text).notNull()
            }
        }
        migrator.registerMigration("reader-annotation-images") { db in
            try db.create(table: "annotationImage") { t in
                t.column("layerID", .integer).notNull().references("annotationLayer", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("data", .blob).notNull()
                t.primaryKey(["layerID", "page"])
            }
        }
        migrator.registerMigration("reader-page-links") { db in
            try db.create(table: "pageLink") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("fromPage", .integer).notNull()
                t.column("fromX", .double).notNull()
                t.column("fromY", .double).notNull()
                t.column("toPage", .integer).notNull()
                t.column("toX", .double).notNull()
                t.column("toY", .double).notNull()
            }
        }
        migrator.registerMigration("reader-page-buttons") { db in
            try db.create(table: "pageButton") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("x", .double).notNull()
                t.column("y", .double).notNull()
                t.column("action", .text).notNull()
                t.column("value", .text).notNull()
                t.column("label", .text).notNull()
                t.column("isRing", .boolean).notNull()
            }
        }
        migrator.registerMigration("reader-text-fonts") { db in
            try db.alter(table: "annotationMark") { t in
                t.add(column: "fontFamily", .text).notNull().defaults(to: "Helvetica")
                t.add(column: "fontStyle", .text).notNull().defaults(to: "Regular")
            }
        }
        migrator.registerMigration("reader-stamp-tint") { db in
            try db.alter(table: "annotationMark") { t in t.add(column: "tinted", .boolean) }
        }
        migrator.registerMigration("reader-page-crops") { db in
            try db.create(table: "pageCrop") { t in
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("x", .double).notNull()
                t.column("y", .double).notNull()
                t.column("width", .double).notNull()
                t.column("height", .double).notNull()
                t.primaryKey(["scoreID", "page"])
            }
        }
        migrator.registerMigration("reader-page-geometry") { db in
            try db.alter(table: "pageCrop") { t in
                t.add(column: "angle", .double).notNull().defaults(to: 0)
                t.add(column: "split", .double)
            }
        }
        migrator.registerMigration("reader-last-half") { db in
            try db.alter(table: "score") { t in t.add(column: "lastHalf", .integer).notNull().defaults(to: 0) }
        }
        migrator.registerMigration("reader-pdf-layer") { db in
            // Imported and user-named layers keep their original roles, including ones named "PDF".
            try db.execute(sql: """
                ALTER TABLE annotationLayer ADD COLUMN isPDFLayer BOOLEAN NOT NULL DEFAULT 0
                    CHECK (isPDFLayer = 0 OR (isPDFLayer = 1 AND page IS NOT NULL AND page >= 0));
                CREATE UNIQUE INDEX annotationLayer_pdfPage ON annotationLayer(scoreID, page)
                    WHERE isPDFLayer = 1;
                """)
        }
        migrator.registerMigration("reader-text-width") { db in
            try db.execute(sql: """
                ALTER TABLE annotationMark ADD COLUMN textWidth REAL
                    CHECK (textWidth IS NULL OR (kind = 'text' AND textWidth > 0))
                """)
        }
    }

    static func markOrientation(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("reader-mark-orientation") { db in
            try db.alter(table: "annotationMark") { $0.add(column: "orientation", .text) }
        }
    }

    static func halfTurnGuides(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("reader-half-turn-guides") { db in
            try db.execute(sql: """
                CREATE TABLE halfTurnGuide (
                    scoreID INTEGER NOT NULL REFERENCES score(id) ON DELETE CASCADE,
                    sha256 TEXT NOT NULL,
                    page INTEGER NOT NULL CHECK(page >= 0),
                    half INTEGER NOT NULL CHECK(half IN (0, 1)),
                    fraction REAL NOT NULL CHECK(fraction > 0 AND fraction <= 1),
                    PRIMARY KEY(scoreID, sha256, page, half)
                )
                """)
        }
    }
}
