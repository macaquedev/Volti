import Foundation

struct ScoreMIDI: Codable, Equatable, Sendable {
    var open: MIDICommand? = nil
    var send: [MIDICommand] = []
    var presetID: UUID? = nil
}

/// Batch edits never copy an Open shortcut from one score to another.
/// A nil entry denotes unreadable stored commands, not an empty score.
struct MIDIBatchDraft {
    enum Mode { case append, replace }

    let isEditable: Bool
    private let existingIDs: Set<UUID>
    private let hasPreset: Bool
    var offersReplacement: Bool { !existingIDs.isEmpty || hasPreset }
    var mode: Mode = .append {
        didSet {
            // A score can link only one preset. Append must not displace it.
            if !canEditPreset { draft.presetID = nil }
        }
    }
    var draft = ScoreMIDI() {
        didSet {
            // Assign identities at insertion time, never during dirty checks or save.
            var used = existingIDs
            for index in draft.send.indices {
                while !used.insert(draft.send[index].id).inserted {
                    draft.send[index].id = UUID()
                }
            }
        }
    }

    init(_ values: [ScoreMIDI?]) {
        isEditable = values.count > 1 && values.allSatisfy { $0 != nil }
        hasPreset = values.contains { $0?.presetID != nil }
        existingIDs = Set(values.flatMap { $0?.send.map(\.id) ?? [] })
    }

    var canEditPreset: Bool { isEditable && (!hasPreset || mode == .replace) }

    var hasChanges: Bool {
        isEditable && (mode == .replace || !draft.send.isEmpty || (canEditPreset && draft.presetID != nil))
    }

    func applying(to value: ScoreMIDI) -> ScoreMIDI {
        guard hasChanges else { return value }
        var result = value
        if mode == .replace { result.send = draft.send }
        else { result.send += draft.send }
        if canEditPreset, let preset = draft.presetID { result.presetID = preset }
        return result
    }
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

    private static let channelRange = 1...16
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

    /// Blank fields are valid drafts. A command still needs all its required
    /// values before it can produce packets. In particular nil is not song 0.
    var hasValidFields: Bool {
        switch kind {
        case .program:
            Self.validChannelNumber(channel: channel, number: program) && hasValidBanks
        case .control:
            Self.validChannelNumber(channel: channel, number: control) && Self.valid(value)
        case .song:
            Self.valid(song)
        case .delay:
            Self.valid(milliseconds, in: Self.delayRange)
        case .hex:
            hex.isEmpty || !Self.parse(hex).isEmpty
        }
    }

    private static func valid(_ field: Int?, in range: ClosedRange<Int> = 0...127) -> Bool {
        field.map(range.contains) ?? true
    }

    private static func validChannelNumber(channel: Int?, number: Int?) -> Bool {
        valid(channel, in: channelRange) && valid(number)
    }

    private var hasValidBanks: Bool { Self.valid(msb) && Self.valid(lsb) }

    static func programBytes(channel: Int?, number: Int?) -> [UInt8]? {
        guard let channel, let number, validChannelNumber(channel: channel, number: number) else { return nil }
        return [0xC0 | UInt8(channel - 1), UInt8(number)]
    }

    static func controlBytes(channel: Int?, number: Int?, value: Int?) -> [UInt8]? {
        guard let channel, let number, let value,
              validChannelNumber(channel: channel, number: number), valid(value) else { return nil }
        return [0xB0 | UInt8(channel - 1), UInt8(number), UInt8(value)]
    }

    static func songBytes(number: Int?) -> [UInt8]? {
        guard let number, valid(number) else { return nil }
        return [0xF3, UInt8(number)]
    }

    var packets: [[UInt8]] {
        switch kind {
        case .program:
            guard let change = Self.programBytes(channel: channel, number: program) else { return [] }
            var messages: [[UInt8]] = []
            for (number, bank) in [(0, msb), (32, lsb)] {
                guard let bank else { continue }
                guard let packet = Self.controlBytes(channel: channel, number: number, value: bank) else { return [] }
                messages.append(packet)
            }
            messages.append(change)
            return messages
        case .control:
            return Self.controlBytes(channel: channel, number: control, value: value).map { [$0] } ?? []
        case .song:
            return Self.songBytes(number: song).map { [$0] } ?? []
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
