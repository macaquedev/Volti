@main
enum MIDISendChecks {
    @MainActor
    static func main() async throws {
        var bank = MIDICommand(openKind: .program)
        bank.program = 30
        var pause = MIDICommand(kind: .delay)
        pause.milliseconds = 45
        var song = MIDICommand(kind: .song)
        song.song = 0
        let preset = MIDIPreset(name: "Example", commands: [bank, pause])
        let blank = MIDICommand.Kind.allCases.map(MIDICommand.init(kind:))
        let settings = ScoreMIDI(send: blank + [song], presetID: preset.id)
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
        // Button commands have no preset. Only record in memory, including
        // when a page button is replaced while an earlier delay is pending.
        pause.milliseconds = 42
        let button = ScoreMIDI(send: [song, pause, song])
        for remainsCurrent in [true, false] {
            var current = true
            packets = []
            delays = []
            try await MIDISendSequence.run(button, loadPresets: { fatalError() }, current: { current },
                                           wait: { delays.append($0); current = remainsCurrent },
                                           emit: { packets.append($0); return true })
            precondition(delays == [42])
            precondition(packets == (remainsCurrent ? [[0xF3, 0], [0xF3, 0]] : [[0xF3, 0]]))
        }
        pause.milliseconds = Int.max
        try await MIDISendSequence.run(ScoreMIDI(send: [pause, song]), loadPresets: { fatalError() },
                                       current: { true }, wait: { _ in fatalError() }, emit: { _ in fatalError() })
        print("MIDI send sequence checks passed")
    }
}
