import Foundation
import GRDB

func checkMIDIStorage() async throws {
    let queue = try DatabaseQueue()
    let migrator = AppDatabase.migrator
    try migrator.migrate(queue, upTo: "reflow-zones")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id, filename, title, addedAt, sha256, fileSize, modifiedAt, midiChannel, midiProgram)
            VALUES (1, 'A.pdf', 'A', CURRENT_TIMESTAMP, 'abc', 42, CURRENT_TIMESTAMP, 1, 0)
            """)
    }
    try migrator.migrate(queue)
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let original = try await queue.read { db in try Score.fetchOne(db, key: 1)! }
    precondition(original.midiData == nil && original.midi.open?.program == 0 && original.midi.send.count == 1)
    let command = MIDICommand(kind: .song)
    let delay = MIDICommand(kind: .delay)
    let presets = [MIDIPreset(name: "First", commands: [command, delay]), MIDIPreset(name: "Second", commands: [])]
    try await store.saveMIDIPresets(presets, replacing: [])
    do {
        try await store.saveMIDIPresets([], replacing: [])
        preconditionFailure("Overwrote newer presets")
    } catch MIDIStorage.Conflict.presets {}
    do {
        try await store.saveMIDIPresets(presets + presets, replacing: presets)
        preconditionFailure("Accepted duplicate preset IDs")
    } catch MIDIStorage.Conflict.duplicate {}
    let reordered = Array(presets.reversed())
    try await store.saveMIDIPresets(reordered, replacing: presets)
    let reopened = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let loaded = try await reopened.midiPresets()
    precondition(loaded == reordered)

    var edited = original
    edited.midi = ScoreMIDI(open: command, send: [delay, command], presetID: presets[0].id)
    let saved = try await store.save([edited], originals: [original])[0]
    precondition(saved.midi == edited.midi && saved.midiProgram == nil && saved.midiChannel == nil)
    var unrelated = original
    ForScoreMetadata(composer: "Composer").apply(to: &unrelated)
    let imported = try await reopened.save([unrelated], originals: [original])[0]
    precondition(imported.composer == "Composer" && imported.midi == edited.midi)
    var stale = original
    stale.midi = ScoreMIDI()
    do {
        _ = try await reopened.save([stale], originals: [original])
        preconditionFailure("Stale MIDI edits overwrote newer commands")
    } catch MIDIStorage.Conflict.score {}
    try await reopened.saveMIDIPresets([], replacing: loaded)
    let remaining = try await store.midiPresets()
    let current = try await queue.read { db in try Score.fetchOne(db, key: 1)! }
    precondition(remaining.isEmpty && current.midi == saved.midi)

    // Different malformed bytes project to the same single-score draft.
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET midiData = X'FF' WHERE id = 1")
    }
    let damaged = try await queue.read { db in try Score.fetchOne(db, key: 1)! }
    try await queue.write { db in
        try db.execute(sql: "UPDATE score SET midiData = X'FE' WHERE id = 1")
    }
    var repair = damaged
    repair.midi = edited.midi
    do {
        _ = try await store.save([repair], originals: [damaged])
        preconditionFailure("Overwrote a different unreadable MIDI payload")
    } catch MIDIStorage.Conflict.score {}
    let live = try await queue.read { db in try Score.fetchOne(db, key: 1)! }
    precondition(live.midi == damaged.midi && live.midiData == Data([0xFE]))
    print("PASS: MIDI migration, preset order and identity, metadata isolation and stale writes")
}
