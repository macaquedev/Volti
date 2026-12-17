import Foundation

extension ForScoreButton {
    /// Command IDs belong to one local button. Repeated file records in
    /// a setlist compare by content, and each imported copy gets fresh IDs.
    struct MIDI: Equatable, Sendable {
        private let command: MIDICommand

        static func == (lhs: Self, rhs: Self) -> Bool {
            var other = rhs.command
            other.id = lhs.command.id
            return lhs.command == other
        }

        var local: MIDICommand {
            var copy = command
            copy.id = UUID()
            return copy
        }

        var byteCount: Int { MemoryLayout<MIDICommand>.stride + command.hex.utf8.count }

        init(_ command: MIDICommand) throws {
            guard command.hex.utf8.count <= ForScoreMetadata.maxTextBytes, command.hasValidFields else { throw invalid }
            self.command = command
        }

        init(field: PlistValue) throws {
            guard let row = field.dict, let name = row["kind"]?.string,
                  let kind = MIDICommand.Kind.allCases.first(where: { $0.archive.name == name }),
                  row["value"] != nil else { throw invalid }
            var command = MIDICommand(kind: kind)
            let numbers = kind.archive.numbers
            guard row.count == (kind == .hex ? 2 : numbers.count + 1) else { throw invalid }
            for (key, item) in row where key != "kind" {
                if kind == .hex, key == "value", let text = item.string {
                    command.hex = text
                } else {
                    guard let path = numbers[key], let value = item.integer(allowReal: true) else {
                        throw invalid
                    }
                    // Native numeric fields distinguish blank (-1) from explicit zero.
                    command[keyPath: path] = value == -1 ? nil : value
                }
            }
            try self.init(command)
        }

        var fields: [String: Any] {
            let layout = command.kind.archive
            var result: [String: Any] = ["kind": layout.name]
            if command.kind == .hex { result["value"] = command.hex }
            for (key, path) in layout.numbers {
                result[key] = command[keyPath: path] ?? -1
            }
            return result
        }
    }
}

private extension MIDICommand.Kind {
    var archive: (name: String, numbers: [String: WritableKeyPath<MIDICommand, Int?>]) {
        switch self {
        case .program: ("programChange", ["channel": \.channel, "msb": \.msb, "lsb": \.lsb, "value": \.program])
        case .control: ("controlChange", ["channel": \.channel, "cc": \.control, "value": \.value])
        case .song: ("songSelect", ["value": \.song])
        case .hex: ("hex", [:])
        case .delay: ("delay", ["value": \.milliseconds])
        }
    }
}
