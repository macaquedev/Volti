import GRDB

enum CollectionsMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("ui-setlists") { db in
            try db.create(table: "setlist") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
                t.column("isFolder", .boolean).notNull().defaults(to: false)
                t.column("parentID", .integer).references("setlist", onDelete: .cascade)
                t.column("position", .integer).notNull().defaults(to: 0)
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "setlistItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("setlistID", .integer).notNull().indexed().references("setlist", onDelete: .cascade)
                t.column("scoreID", .integer).references("score", onDelete: .cascade)
                t.column("placeholderTitle", .text)
                t.column("position", .integer).notNull().defaults(to: 0)
            }
        }
        migrator.registerMigration("ui-page-bookmarks") { db in
            try db.create(table: "pageBookmark") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("startPage", .integer).notNull()
                t.column("endPage", .integer)
                t.column("createdAt", .datetime).notNull()
            }
        }
    }
}
