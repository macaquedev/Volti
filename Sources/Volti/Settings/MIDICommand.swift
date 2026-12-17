import Foundation

struct ScoreMIDI: Codable, Equatable, Sendable {
    var open: MIDICommand? = nil
    var send: [MIDICommand] = []
    var presetID: UUID? = nil
}

struct MIDIPreset: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var commands: [MIDICommand]
}

struct MIDICommand: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case program, control, hex, song, delay
    }

    static let delayRange = 0...60_000
    static let maxPacketSize = 256

    var id = UUID()
    var kind: Kind
    var channel: Int?
    var msb: Int?
    var lsb: Int?
    var program: Int?
    var control: Int?
    var value: Int?
    var song: Int?
    var milliseconds: Int?
    var hex = ""

    init(kind: Kind) {
        self.kind = kind
        if kind == .song { song = 0 }
    }

    init(openKind: Kind) {
        self.init(kind: openKind)
        if kind == .program {
            channel = 1
            msb = 0
            lsb = 0
            program = 0
        }
    }

    static func programBytes(channel: Int?, number: Int?) -> [UInt8]? {
        guard let channel, (1...16).contains(channel), let number, (0...127).contains(number) else { return nil }
        return [0xC0 | UInt8(channel - 1), UInt8(number)]
    }

    var packets: [[UInt8]] {
        switch kind {
        case .program:
            guard let channel, let change = Self.programBytes(channel: channel, number: program) else { return [] }
            let offset = UInt8(channel - 1)
            var messages: [[UInt8]] = []
            for (number, bank) in [(UInt8(0), msb), (UInt8(32), lsb)] {
                guard let bank else { continue }
                guard (0...127).contains(bank) else { return [] }
                messages.append([0xB0 | offset, number, UInt8(bank)])
            }
            messages.append(change)
            return messages
        case .control:
            guard let channel, (1...16).contains(channel), let control, (0...127).contains(control),
                  let value, (0...127).contains(value) else { return [] }
            return [[0xB0 | UInt8(channel - 1), UInt8(control), UInt8(value)]]
        case .song:
            guard let song, (0...127).contains(song) else { return [] }
            return [[0xF3, UInt8(song)]]
        case .hex:
            return Self.parse(hex)
        case .delay:
            return []
        }
    }

    private static func parse(_ hex: String) -> [[UInt8]] {
        var bytes: [UInt8] = []
        var high: UInt8?
        for digit in hex.utf8 {
            let nibble: UInt8
            switch digit {
            case 9, 10, 13, 32: continue
            case 48...57: nibble = digit - 48
            case 65...70: nibble = digit - 55
            case 97...102: nibble = digit - 87
            default: return []
            }
            if let upper = high {
                guard bytes.count < maxPacketSize else { return [] }
                bytes.append(upper << 4 | nibble)
                high = nil
            } else {
                high = nibble
            }
        }
        guard high == nil, let status = bytes.first else { return [] }
        if status == 0xF0 {
            guard bytes.count >= 3, bytes.last == 0xF7,
                  bytes.dropFirst().dropLast().allSatisfy({ $0 < 128 }) else { return [] }
        } else {
            guard let count = messageLength(status), count == bytes.count,
                  bytes.dropFirst().allSatisfy({ $0 < 128 }) else { return [] }
        }
        return [bytes]
    }

    static func messageLength(_ status: UInt8) -> Int? {
        switch status {
        case 0x80...0xBF, 0xE0...0xEF, 0xF2: 3
        case 0xC0...0xDF, 0xF1, 0xF3: 2
        case 0xF6: 1
        default: nil
        }
    }
}
