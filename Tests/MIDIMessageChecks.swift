import Foundation

@main
enum MIDIMessageChecks {
    static func main() throws {
        func decode(_ packets: [UInt8]...) -> [MIDIMessage] {
            var batch = MIDIPacketBatch()
            for packet in packets {
                packet.withUnsafeBufferPointer { batch.append($0) }
            }
            return batch.messages
        }
        for channel in 1...16 {
            for number in 0...127 {
                let bytes = MIDIMessage.programBytes(channel: channel, number: number)!
                precondition(decode(bytes) == [.program(channel: channel, number: number)])
            }
        }
        for channel in [Int.min, 0, 17, Int.max] {
            precondition(MIDIMessage.programBytes(channel: channel, number: 1) == nil)
        }
        for number in [-1, 128] {
            precondition(MIDIMessage.programBytes(channel: 1, number: number) == nil)
        }
        precondition(MIDIMessage.programBytes(channel: nil, number: 1) == nil)
        precondition(MIDIMessage.programBytes(channel: 1, number: nil) == nil)
        precondition(decode([0xF0, 1, 2, 3, 0xF7, 0xE1, 0, 0, 0x90, 60, 0xCA]) == [
            .raw([0xF0, 1, 2, 3, 0xF7]), .raw([0xE1, 0, 0])
        ])
        precondition(decode([0x9F, 60, 0xF8, 96, 60, 0, 0x80, 42, 58, 0xB4, 123, 0, 0xC2, 7]) == [
            .raw([0x9F, 60, 96]), .note(channel: 16, number: 60, down: true),
            .raw([0x9F, 60, 0]), .note(channel: 16, number: 60, down: false),
            .raw([0x80, 42, 58]), .note(channel: 1, number: 42, down: false),
            .control(channel: 5, number: 123, value: 0), .silence(channel: 5), .program(channel: 3, number: 7)
        ])
        // Capture only the first complete message, preserving the original
        // channel and bytes, including the velocity carried by a raw note.
        for (bytes, kind): ([UInt8], MIDICommand.Kind) in [
            ([0xCF, 127], .program), ([0xB1, 123, 0], .control), ([0xF3, 7], .song),
            ([0x90, 60, 112], .hex), ([0xF0, 7, 3, 0xF7], .hex)
        ] {
            let command = MIDIMessage.learn(decode(bytes + [0xC2, 9]))
            precondition(command?.kind == kind && command?.packets == [bytes])
        }
        // Learn must keep the first complete command even across a packet
        // boundary, ignoring real-time bytes and retaining the exact payload.
        let exclusive: [UInt8] = [0xF0, 0x7D, 1, 2, 3, 0xF7]
        for split in 1..<exclusive.count {
            let messages = decode(Array(exclusive.prefix(split)), [0xF8], Array(exclusive.dropFirst(split)), [0xC0, 5])
            precondition(messages == [.raw(exclusive), .program(channel: 1, number: 5)])
            precondition(MIDIMessage.learn(messages)?.packets == [exclusive])
        }
        let prefix = [UInt8(0xF0)] + Array(repeating: 1, count: MIDICommand.maxPacketSize - 2)
        precondition(decode(prefix, [0xF7]) == [.raw(prefix + [0xF7])])
        precondition(decode(prefix, [1], [0xF7]).isEmpty)
        precondition(decode([0xF0, 1], [0xC0, 5], [0xF7]) == [.program(channel: 1, number: 5)])
        precondition(decode([0xF0, 1]).isEmpty && decode([2, 0xF7]).isEmpty)
        precondition(decode([0xC0, 5], [6]) == [.program(channel: 1, number: 5)])
        precondition(MIDIMessage.learn(decode([0xF8, 0xC0])) == nil)
        precondition(MIDIMessage.learn([.note(channel: 1, number: 60, down: true), .silence(channel: 1)]) == nil)
        precondition(MIDIMessage.learn([.program(channel: 0, number: 1), .raw([0xF0, 1])]) == nil)
        var matcher = MIDIMatcher()
        func matches(_ bytes: [UInt8], _ command: MIDICommand) -> Int {
            decode(bytes).compactMap { matcher.consume($0) }.filter { $0.matches(command) }.count
        }
        let initial = MIDICommand(openKind: .program)
        precondition(initial.packets == [[0xB0, 0, 0], [0xB0, 32, 0], [0xC0, 0]])
        precondition(matches([0xC0, 0], initial) == 1)
        var program = MIDICommand(kind: .program)
        precondition(program.packets.isEmpty && program.channel == nil)
        program.channel = 16
        program.program = 127
        precondition(program.packets == [[0xCF, 127]])
        let legacy = program
        program.msb = 2
        program.lsb = 7
        precondition(program.packets == [[0xBF, 0, 2], [0xBF, 32, 7], [0xCF, 127]])
        precondition(matches([0xBF, 0, 2, 32, 0xF8, 7, 0xCF, 127], program) == 1)
        precondition(matches([0xC0, 0], initial) == 1)
        // Reject invalid controller values before changing either stored bank.
        for channel in [Int.min, 0, 17, Int.max] {
            precondition(matcher.consume(.control(channel: channel, number: 0, value: 1)) == nil)
        }
        for invalid in [Int.min, -1, 128, Int.max] {
            precondition(matcher.consume(.control(channel: 16, number: invalid, value: 1)) == nil)
            precondition(matcher.consume(.control(channel: 16, number: 0, value: invalid)) == nil)
            precondition(matcher.consume(.control(channel: 16, number: 32, value: invalid)) == nil)
            precondition(matcher.consume(.song(number: invalid)) == nil)
            precondition(matches([0xCF, 127], program) == 1)
            var invalidBank = program
            invalidBank.lsb = invalid
            precondition(invalidBank.packets.isEmpty)
        }
        precondition(matches([0xBF, 32, 9, 0xCF, 127], program) == 0)
        precondition(matches([0xCF, 127], legacy) == 1)
        program.msb = 128
        precondition(program.packets.isEmpty)
        var control = MIDICommand(kind: .control)
        control.channel = 2
        control.control = 123
        precondition(control.packets.isEmpty)
        control.value = 0
        precondition(control.packets == [[0xB1, 123, 0]])
        precondition(matches([0xB1, 123, 0], control) == 1)
        for kind in MIDICommand.Kind.allCases {
            let blank = MIDICommand(kind: kind)
            precondition(blank.hasValidFields && blank.packets.isEmpty)
        }
        var song = MIDICommand(kind: .song)
        precondition(song.song == nil && matches([0xF3, 0], song) == 0)
        song.song = 0
        precondition(song.packets == [[0xF3, 0]])
        precondition(matches([0xF3, 0, 0], song) == 1)
        for number in [0, 127] {
            song.song = number
            precondition(song.packets == [[0xF3, UInt8(number)]])
            precondition(matcher.consume(.song(number: number))?.matches(song) == true)
            for channel in [1, 16] {
                control.channel = channel
                control.control = number
                control.value = 127 - number
                precondition(control.packets == [[0xB0 | UInt8(channel - 1), UInt8(number), UInt8(127 - number)]])
                let message = MIDIMessage.control(channel: channel, number: number, value: 127 - number)
                precondition(matcher.consume(message)?.matches(control) == true)
            }
        }
        for value in [Int.min, -1, 128, Int.max] {
            song.song = value
            control.value = value
            precondition(!song.hasValidFields && !control.hasValidFields)
            precondition(song.packets.isEmpty && control.packets.isEmpty)
        }
        var hex = MIDICommand(kind: .hex)
        for invalid in ["", "0", "q1", "FF", "7F", "F0 01", "F0 F7", "B0 20", "F3 80", "C00001",
                        "F0" + String(repeating: "01", count: 255) + "F7"] {
            hex.hex = invalid
            precondition(hex.packets.isEmpty)
        }
        for code in ["c0 00", "b0 7B 00", "F3 07", "90 3C 7f", "F0" + String(repeating: "01", count: 254) + "F7"] {
            hex.hex = code
            precondition(hex.packets.count == 1 && matches(hex.packets[0], hex) == 1)
        }
        let delay = MIDICommand(kind: .delay)
        precondition(delay.milliseconds == nil && delay.packets.isEmpty)
        let preset = MIDIPreset(name: "Test", commands: [legacy, hex, delay])
        let score = ScoreMIDI(open: initial, send: preset.commands, presetID: preset.id)
        let restored = try JSONDecoder().decode(ScoreMIDI.self, from: JSONEncoder().encode(score))
        let decodedPreset = try JSONDecoder().decode(MIDIPreset.self, from: JSONEncoder().encode(preset))
        precondition(restored == score && decodedPreset == preset)

        var notes = MIDIHeldNotes()
        precondition(notes.press(60, channel: 1))
        precondition(!notes.press(60, channel: 2))
        precondition(notes.press(64, channel: 1))
        precondition(notes.silence(channel: 1) == [64])
        precondition(notes.release(60, channel: 2))
        precondition(!notes.release(60, channel: 2))
        print("MIDI message checks passed")
    }
}
