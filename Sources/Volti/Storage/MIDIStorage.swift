import Foundation
import GRDB

enum MIDIStorage {
    enum Conflict: LocalizedError {
        case score, presets, duplicate

        var errorDescription: String? {
            switch self {
            case .score: "The score or its MIDI commands changed. Reopen Metadata to see the latest version."
            case .presets: "The MIDI presets changed. Reload them before editing."
            case .duplicate: "The MIDI preset list contains duplicate identifiers."
            }
        }
    }

    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("score-midi-commands") { db in
            try db.alter(table: "score") { $0.add(column: "midiData", .blob) }
            // One ordered library-wide list, independent of any score.
            try db.execute(sql: """
                CREATE TABLE midiPresetLibrary (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    presets BLOB NOT NULL
                )
                """)
        }
    }

    static func validate(_ presets: [MIDIPreset]) throws {
        guard Set(presets.map(\.id)).count == presets.count,
              presets.allSatisfy({ Set($0.commands.map(\.id)).count == $0.commands.count })
        else { throw Conflict.duplicate }
    }

    static func presets(in db: Database) throws -> [MIDIPreset] {
        guard let data = try Data.fetchOne(db, sql: "SELECT presets FROM midiPresetLibrary WHERE id = 1") else { return [] }
        let presets = try JSONDecoder().decode([MIDIPreset].self, from: data)
        try validate(presets)
        return presets
    }
}

extension ScoreStore {
    func midiPresets() async throws -> [MIDIPreset] {
        try await dbQueue.read { db in try MIDIStorage.presets(in: db) }
    }

    func saveMIDIPresets(_ presets: [MIDIPreset], replacing baseline: [MIDIPreset]) async throws {
        try MIDIStorage.validate(presets)
        try await dbQueue.write { db in
            try Task.checkCancellation()
            guard try MIDIStorage.presets(in: db) == baseline else { throw MIDIStorage.Conflict.presets }
            guard presets != baseline else { return }
            let data = try JSONEncoder().encode(presets)
            try db.execute(sql: "INSERT OR REPLACE INTO midiPresetLibrary (id, presets) VALUES (1, ?)",
                           arguments: [data])
        }
    }
}
