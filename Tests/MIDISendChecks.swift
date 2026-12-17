@main
enum MIDISendChecks {
    @MainActor
    static func main() async throws {
        var bank = MIDICommand(openKind: .program)
        bank.program = 30
        var pause = MIDICommand(kind: .delay)
        pause.milliseconds = 45
        let song = MIDICommand(kind: .song)
        let preset = MIDIPreset(name: "Example", commands: [bank, pause])
        let settings = ScoreMIDI(send: [.init(kind: .control), song], presetID: preset.id)
        var packets: [[UInt8]] = []
        var delays: [Int] = []
        let prefix: [[UInt8]] = [[0xB0, 0, 0], [0xB0, 32, 0], [0xC0, 30]]
        try await MIDISendSequence.run(settings, loadPresets: { [preset] }, current: { true }, wait: {
            precondition(packets == prefix)
            delays.append($0)
        }, emit: { packets.append($0); return true })
        precondition(packets == prefix + [[0xF3, 0]] && delays == [45])

        packets = []
        var focused = true
        try await MIDISendSequence.run(settings, loadPresets: { [preset] }, current: { focused },
                                       wait: { _ in focused = false }, emit: { packets.append($0); return true })
        precondition(packets == prefix)
        packets = []
        var presets = [preset]
        try await MIDISendSequence.run(settings, loadPresets: { presets }, current: { true },
                                       wait: { _ in presets = [] }, emit: { packets.append($0); return true })
        precondition(packets == prefix)

        packets = []
        try await MIDISendSequence.run(settings, loadPresets: { [preset] }, current: { true }, wait: { _ in fatalError() },
                                       emit: { packets.append($0); return false })
        precondition(packets == [prefix[0]])
        let cancelled = Task { @MainActor in
            try await MIDISendSequence.run(ScoreMIDI(send: [pause, song]), loadPresets: { fatalError() },
                                           current: { true }, wait: { _ in withUnsafeCurrentTask { $0?.cancel() } },
                                           emit: { _ in fatalError() })
        }
        try await cancelled.value

        // A stale preset reference must never select another preset by index or name.
        packets = []
        let other = MIDIPreset(name: preset.name, commands: [bank])
        try await MIDISendSequence.run(settings, loadPresets: { [other] }, current: { true },
                                       wait: { _ in fatalError() }, emit: { packets.append($0); return true })
        precondition(packets == [[0xF3, 0]])
        try await MIDISendSequence.run(settings, loadPresets: { fatalError() }, current: { false },
                                       wait: { _ in fatalError() }, emit: { _ in fatalError() })
        pause.milliseconds = Int.max
        try await MIDISendSequence.run(ScoreMIDI(send: [pause, song]), loadPresets: { fatalError() },
                                       current: { true }, wait: { _ in fatalError() }, emit: { _ in fatalError() })
        print("MIDI send sequence checks passed")
    }
}
