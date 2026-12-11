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

        CollectionsMigrations.register(in: &migrator)

        return migrator
    }
}
