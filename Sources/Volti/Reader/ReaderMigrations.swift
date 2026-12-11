import GRDB

enum ReaderMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("reader-page-flags") { db in
            try db.create(table: "pageFlag") { t in
                t.column("scoreID", .integer).notNull().references("score", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.primaryKey(["scoreID", "page"])
            }
        }
    }
}
