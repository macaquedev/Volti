import GRDB

enum MetadataMigrations {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v3-score-metadata") { db in
            try db.alter(table: "score") { t in
                t.add(column: "genres", .text)
                t.add(column: "tags", .text)
                t.add(column: "labels", .text)
                t.add(column: "reference", .text)
                t.add(column: "rating", .integer).notNull().defaults(to: 0)
                t.add(column: "difficulty", .integer).notNull().defaults(to: 0)
                t.add(column: "durationSeconds", .integer)
                t.add(column: "tempo", .integer)
                t.add(column: "musicalKey", .text)
                t.add(column: "coverPage", .integer).notNull().defaults(to: 0)
                t.add(column: "audioFilename", .text)
                t.add(column: "midiProgram", .integer)
                t.add(column: "midiChannel", .integer)
                t.add(column: "deletedAt", .datetime)
            }
            try db.create(table: "pageFlag") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("scoreID", .integer).notNull().indexed().references("score", onDelete: .cascade)
                t.column("page", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
                t.uniqueKey(["scoreID", "page"])
            }
        }
    }

    static func registerAudio(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("score-audio-tracks") { db in
            try db.alter(table: "score") { $0.add(column: "audioData", .blob) }
            let rows = try Row.fetchAll(db, sql: "SELECT id, audioFilename FROM score WHERE audioFilename IS NOT NULL")
            for row in rows {
                let id: Int64 = row["id"], name: String = row["audioFilename"]
                let data = try ScoreTrack.encode([.file(name)])
                try db.execute(sql: "UPDATE score SET audioData = ? WHERE id = ?", arguments: [data, id])
            }
            try db.alter(table: "score") { $0.drop(column: "audioFilename") }
        }
    }
}
