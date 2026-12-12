import GRDB

enum ImportMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("import-forscore-layers") { db in
            try db.create(table: "forScoreImportedLayer") { t in
                t.primaryKey("layerID", .integer).references("annotationLayer", onDelete: .cascade)
            }
        }
    }
}
