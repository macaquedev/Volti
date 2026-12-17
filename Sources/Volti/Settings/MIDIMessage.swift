import Foundation

enum MIDIMessage: Equatable, Sendable {
    case program(channel: Int, number: Int)
    case control(channel: Int, number: Int, value: Int)
    case song(number: Int)
    case raw([UInt8])
    // Synth events are separate so an exact hex match retains note velocity.
    case note(channel: Int, number: Int, down: Bool)
    case silence(channel: Int)

    static func programBytes(channel: Int?, number: Int?) -> [UInt8]? {
        MIDICommand.programBytes(channel: channel, number: number)
    }

    /// Only the first complete command is learned. The entire input batch,
    /// including any paired synth events, belongs to the listening editor.
    static func learn(_ messages: [Self]) -> MIDICommand? {
        for message in messages {
            var command: MIDICommand
            switch message {
            case let .program(channel, number):
                command = MIDICommand(kind: .program)
                command.channel = channel
                command.program = number
            case let .control(channel, number, value):
                command = MIDICommand(kind: .control)
                command.channel = channel
                command.control = number
                command.value = value
            case let .song(number):
                command = MIDICommand(kind: .song)
                command.song = number
            case let .raw(bytes):
                guard bytes.count <= MIDICommand.maxPacketSize else { continue }
                command = MIDICommand(kind: .hex)
                command.hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            case .note, .silence: continue
            }
            if !command.packets.isEmpty { return command }
        }
        return nil
    }
}

/// A SysEx message can span packets in one input list. Keep its bounded
/// prefix only for that callback. Channel running status stays packet-local.
struct MIDIPacketBatch {
    private(set) var messages: [MIDIMessage] = []
    private var exclusive: [UInt8] = []

    mutating func append(_ bytes: UnsafeBufferPointer<UInt8>) {
        var status: UInt8 = exclusive.isEmpty ? 0 : 0xF0
        var pending: UInt8?
        for byte in bytes {
            if byte >= 0xF8 { continue }
            if byte >= 0x80 {
                pending = nil
                if byte == 0xF7, status == 0xF0, exclusive.count >= 2 {
                    exclusive.append(byte)
                    messages.append(.raw(exclusive))
                }
                exclusive = []
                status = byte
                if byte == 0xF0 { exclusive = [byte] }
                if byte == 0xF6 { messages.append(.raw([byte])) }
                continue
            }
            if status == 0xF0 {
                guard exclusive.count < MIDICommand.maxPacketSize - 1 else {
                    status = 0
                    exclusive = []
                    continue
                }
                exclusive.append(byte)
                continue
            }
            guard let length = MIDICommand.messageLength(status), length > 1 else { continue }
            if length == 3 && pending == nil { pending = byte; continue }
            let channel = Int(status & 15) + 1
            let first = pending ?? byte
            switch status {
            case 0xC0...0xCF: messages.append(.program(channel: channel, number: Int(first)))
            case 0xB0...0xBF:
                messages.append(.control(channel: channel, number: Int(first), value: Int(byte)))
                if first == 120 || first == 123 { messages.append(.silence(channel: channel)) }
            case 0xF3: messages.append(.song(number: Int(first)))
            default:
                messages.append(.raw(length == 3 ? [status, first, byte] : [status, first]))
                if (0x80...0x9F).contains(status) {
                    messages.append(.note(channel: channel, number: Int(first), down: status >= 0x90 && byte > 0))
                }
            }
            pending = nil
            if status >= 0xF0 { status = 0 }
        }
    }
}

/// Bank selection belongs to a MIDI channel, not to an individual score.
struct MIDIMatcher: Sendable {
    private var msb = Array(repeating: 0, count: 16)
    private var lsb = Array(repeating: 0, count: 16)

    mutating func consume(_ message: MIDIMessage) -> MIDIMatch? {
        switch message {
        case let .control(channel, number, value):
            guard let packet = MIDICommand.controlBytes(channel: channel, number: number, value: value) else { return nil }
            if number == 0 { msb[channel - 1] = value }
            if number == 32 { lsb[channel - 1] = value }
            return MIDIMatch(packet: packet)
        case let .program(channel, number):
            guard let packet = MIDIMessage.programBytes(channel: channel, number: number) else { return nil }
            return MIDIMatch(packet: packet, msb: msb[channel - 1], lsb: lsb[channel - 1])
        case let .song(number):
            guard let packet = MIDICommand.songBytes(number: number) else { return nil }
            return MIDIMatch(packet: packet)
        case let .raw(packet):
            return MIDIMatch(packet: packet)
        case .note, .silence:
            return nil
        }
    }
}

struct MIDIMatch: Sendable {
    fileprivate let packet: [UInt8]
    fileprivate var msb = 0
    fileprivate var lsb = 0

    func matches(_ command: MIDICommand) -> Bool {
        switch command.kind {
        case .program:
            return MIDICommand.programBytes(channel: command.channel, number: command.program) == packet
                && (command.msb == nil || command.msb == msb)
                && (command.lsb == nil || command.lsb == lsb)
        case .delay: return false
        default: return command.packets.first == packet
        }
    }
}

/// PianoSynth has one output channel. A note stays down until every input
/// channel holding that pitch has released it.
struct MIDIHeldNotes {
    private var channels: [Int: Set<Int>] = [:]

    mutating func press(_ note: Int, channel: Int) -> Bool {
        let wasUp = channels[note] == nil
        channels[note, default: []].insert(channel)
        return wasUp
    }

    mutating func release(_ note: Int, channel: Int) -> Bool {
        guard channels[note]?.remove(channel) != nil, channels[note]?.isEmpty == true else { return false }
        channels[note] = nil
        return true
    }

    mutating func silence(channel: Int) -> [Int] {
        Array(channels.keys).filter { release($0, channel: channel) }
    }
}
