import Foundation

/// Paired button records in a .4sc or a .4ss file dictionary. Store pages
/// relative to the exported PDF and keep local database identities out of it.
struct ForScoreButton: Equatable, Sendable {
    let page: Int
    let x: Double
    let y: Double
    let label: String
    let isRing: Bool
    let action: Action

    enum Action: Equatable, Sendable {
        case metronome(tempo: Int, delay: Int)
        case tempo(String)
        case pitch(note: Int, style: PitchStyle, octave: PitchOctave)
        case openLink(String)
        case playAudio(time: Int, delay: Int)
        case seekAudio(time: Int)
        case note(String)
        case midi([MIDI])
        case goTo(page: Int)
        case navigation(Navigation)
    }

    enum PitchStyle: Int, CaseIterable, Sendable {
        case standard = -1, clarinet = 0, piano = 1, tone = 2
    }

    enum PitchOctave: Int, CaseIterable, Sendable {
        case middle = 0, lower = 1, higher = 2

        var shift: Int {
            switch self {
            case .middle: 0
            case .lower: -1
            case .higher: 1
            }
        }
    }

    enum Navigation: String, Sendable {
        case nextScore = "0", previousScore = "1", partialTurn = "2", fullTurn = "4"
    }

    private enum Kind: Int {
        case metronome = 1, tempo = 2, playAudio = 3, pitch = 4, midi = 5, note = 6, navigation = 7, seekAudio = 8, openLink = 9
    }
    static let invalid = PlistError(message: "Invalid or unsupported forScore page button.")

    func fits(pageCount: Int) -> Bool {
        if case .goTo(let target) = action, !(0..<pageCount).contains(target) { return false }
        return (0..<pageCount).contains(page)
    }

    // Legacy strings contain unescaped pipes, even inside a note. Compare a
    // rendering of the structured fields instead of splitting on delimiters.
    private func legacy(_ kind: Kind, _ value: String, delay: Int) throws -> String {
        guard (0..<Int(Int32.max)).contains(page), (0...1).contains(x), (0...1).contains(y) else {
            throw Self.invalid
        }
        guard action.isValid else { throw Self.invalid }
        let text = String(format: "%.6f|%.6f|", locale: Locale(identifier: "en_US_POSIX"), x, y)
            + "\(kind.rawValue)|\(value)|\(delay).000000|\(label)"
        guard !text.utf8.contains(0), text.utf8.count <= ForScoreMetadata.maxTextBytes else { throw Self.invalid }
        return text
    }

    // A missing audio time or metronome tempo selects the default.
    private static func number(_ value: String) throws -> Int {
        if value.isEmpty { return 0 }
        guard let number = Int(value), String(number) == value else { throw invalid }
        return number
    }

    private struct Destination: Codable {
        let path: String
        let page: Int
    }

    private func fields(filename: String) throws -> (legacy: String, current: [String: Any]) {
        let type: Kind, value: String
        var commands: [[String: Any]] = []
        var delay = 0
        switch action {
        case .metronome(let tempo, let start):
            type = .metronome
            value = tempo == 0 ? "" : String(tempo)
            delay = start
        case .tempo(let bpm):
            type = .tempo
            value = bpm
        case .pitch(let note, let style, let octave):
            type = .pitch
            value = "\(note).\(style.rawValue).\(octave.rawValue)"
        case .openLink(let address):
            type = .openLink
            value = address
        case .playAudio(let time, let start):
            type = .playAudio
            value = time == 0 ? "" : String(time)
            delay = start
        case .seekAudio(let time):
            type = .seekAudio
            value = time == 0 ? "" : String(time)
        case .note(let body):
            type = .note
            value = body
        case .midi(let list):
            type = .midi
            value = ""
            commands = list.map(\.fields)
        case .navigation(let turn):
            type = .navigation
            value = turn.rawValue
        case .goTo(let target):
            guard (0..<Int(Int32.max)).contains(target) else { throw Self.invalid }
            type = .navigation
            let data = try JSONEncoder().encode(Destination(path: filename, page: target + 1))
            value = String(decoding: data, as: UTF8.self)
        }
        // Keyed setlists may reuse a coordinate at 1.0 for an unrelated
        // score's integer rating of 1. Keep integral NSNumbers integral.
        func coordinate(_ number: Double) -> NSNumber {
            if let integer = Int(exactly: number) { return NSNumber(value: integer) }
            return NSNumber(value: number)
        }
        var row: [String: Any] = ["type": type.rawValue, "x": coordinate(x), "y": coordinate(y), "delay": delay,
                                  "midi": commands, "presets": [], "labelStyle": isRing ? 1 : 0,
                                  "kRecoverableDestination": 2]
        if !label.isEmpty { row["label"] = label }
        if !value.isEmpty { row["value"] = value }
        return (try legacy(type, value, delay: delay), row)
    }

    static func write(_ buttons: [Self], to fields: inout [String: Any], filename: String) throws {
        guard buttons.count <= ForScoreShare.maxEntries else { throw invalid }
        var remainingCommands = ForScoreShare.maxEntries
        for case .midi(let list) in buttons.lazy.map(\.action) {
            guard list.count <= remainingCommands else { throw invalid }
            remainingCommands -= list.count
        }
        for (page, rows) in Dictionary(grouping: buttons, by: \.page) {
            let records = try rows.map { try $0.fields(filename: filename) }
            let key = "\(filename)|\(page + 1)|buttons"
            fields[key] = records.map(\.legacy)
            fields[key + "2"] = records.map(\.current)
        }
    }

    static func extract(from fields: inout [String: PlistValue], filename: String, bytes: inout Int) throws -> [Self] {
        let prefix = filename + "|", suffix = "|buttons2"
        var result: [Self] = []
        var remainingCommands = ForScoreShare.maxEntries
        for (key, payload) in fields where key.hasPrefix(prefix) && key.hasSuffix(suffix) {
            let number = key.dropFirst(prefix.count).dropLast(suffix.count)
            let legacyKey = String(key.dropLast())
            guard let page = Int(number), page > 0, String(page) == number,
                  let rows = payload.array, !rows.isEmpty, rows.count <= ForScoreShare.maxEntries - result.count,
                  let legacy = fields.removeValue(forKey: legacyKey)?.array, legacy.count == rows.count else {
                throw invalid
            }
            for (row, old) in zip(rows, legacy) {
                guard let text = old.string else { throw invalid }
                let button = try parse(row, legacy: text, filename: filename, page: page - 1,
                                       remainingCommands: &remainingCommands)
                bytes += text.utf8.count
                if case .midi(let list) = button.action { bytes += list.reduce(0) { $0 + $1.byteCount } }
                guard bytes <= ForScoreShare.maxBytes else { throw invalid }
                result.append(button)
            }
            fields.removeValue(forKey: key)
        }
        // Preserve button order on each page across repeated setlist entries.
        return result.sorted { $0.page < $1.page }
    }

    private static func parse(_ field: PlistValue, legacy: String, filename: String, page: Int,
                              remainingCommands: inout Int) throws -> Self {
        // NSKeyedArchiver may coalesce equal NSNumber values in a setlist,
        // e.g. labelStyle 0 can refer to delay 0.0. Reject booleans and fractions.
        guard let row = field.dict, row.count == 8 + (row["value"] == nil ? 0 : 1) + (row["label"] == nil ? 0 : 1),
              row["kRecoverableDestination"]?.double == 2,
              let x = row["x"]?.double, let y = row["y"]?.double,
              let label = (row["label"] ?? .string("")).string, let value = (row["value"] ?? .string("")).string,
              let style = row["labelStyle"]?.double, style == 0 || style == 1,
              row["presets"] == .array([]), let midi = row["midi"]?.array,
              let delay = row["delay"]?.integer(allowReal: true),
              let code = row["type"]?.integer(allowReal: true),
              let kind = Kind(rawValue: code),
              delay == 0 || kind == .playAudio || kind == .metronome,
              midi.isEmpty || kind == .midi else { throw invalid }
        let action: Action
        switch kind {
        case .metronome:
            action = .metronome(tempo: try number(value), delay: delay)
        case .tempo:
            action = .tempo(value)
        case .pitch:
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, let note = Int(parts[0]),
                  let style = Int(parts[1]).flatMap(PitchStyle.init(rawValue:)),
                  let octave = Int(parts[2]).flatMap(PitchOctave.init(rawValue:)),
                  "\(note).\(style.rawValue).\(octave.rawValue)" == value else { throw invalid }
            action = .pitch(note: note, style: style, octave: octave)
        case .openLink:
            action = .openLink(value)
        case .playAudio, .seekAudio:
            let time = try number(value)
            action = kind == .playAudio ? .playAudio(time: time, delay: delay) : .seekAudio(time: time)
        case .note:
            action = .note(value)
        case .midi:
            guard value.isEmpty, midi.count <= remainingCommands else { throw invalid }
            remainingCommands -= midi.count
            action = .midi(try midi.map(MIDI.init(field:)))
        case .navigation:
            // Native Core Data URIs are private to the sender. Resolve only
            // explicit same-document references, never a local file by name.
            if let turn = Navigation(rawValue: value) {
                action = .navigation(turn)
            } else {
                let data = Data(value.utf8)
                guard let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      fields["uri"] == nil || fields["uri"] is String,
                      fields.keys.allSatisfy({ ["uri", "path", "page"].contains($0) }),
                      let target = try? JSONDecoder().decode(Destination.self, from: data),
                      target.path == filename, target.page > 0 else { throw invalid }
                action = .goTo(page: target.page - 1)
            }
        }
        let result = Self(page: page, x: x, y: y, label: label, isRing: style == 1, action: action)
        guard try result.legacy(kind, value, delay: delay) == legacy else { throw invalid }
        return result
    }
}

extension ForScoreButton.Action {
    var isValid: Bool {
        switch self {
        case .metronome(let tempo, let delay):
            return tempo >= 0 && delay >= 0
        case .tempo(let bpm):
            return bpm.isEmpty || Double(bpm)?.isFinite == true
        case .pitch(let note, _, let octave):
            return note == 0 ? octave == .middle : (1...12).contains(note)
        case .openLink(let address):
            guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return false }
            return url.user == nil && url.password == nil
        case .playAudio(let time, let delay):
            return time >= 0 && delay >= 0
        case .seekAudio(let time):
            return time >= 0
        case .note(let body):
            return !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .midi, .navigation, .goTo:
            return true
        }
    }
}
