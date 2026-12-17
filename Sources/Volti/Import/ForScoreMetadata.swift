import Foundation

/// Optional fields shared by a .4sc and each embedded .4ss file. The title
/// and PDF belong to the enclosing record, even when sharing without extras.
struct ForScoreMetadata: Equatable, Sendable {
    var composer: String?
    var genres: String?
    var tags: String?
    var labels: String?
    var reference: String?
    var rating: Int?
    var difficulty: Int?
    var tempo: Int?
    var musicalKey: String?
    var durationSeconds: Int?
    var pitchSetting: String?

    static let maxTextBytes = 8192
    private static let invalid = PlistError(message: "Invalid or unsupported forScore metadata.")

    private static var strings: [String: WritableKeyPath<Self, String?>] {
        ["composer": \.composer, "genre": \.genres, "keywords": \.tags, "labels": \.labels, "reference": \.reference]
    }
    private static var integers: [String: WritableKeyPath<Self, Int?>] {
        ["rating": \.rating, "difficulty": \.difficulty, "bpm": \.tempo]
    }

    func fields(filename: String) throws -> [String: Any] {
        var fields: [String: Any] = [:]
        let prefix = filename + "|"
        for (key, path) in Self.strings {
            guard let text = self[keyPath: path], !text.isEmpty else { continue }
            guard Self.valid(text) else { throw Self.invalid }
            fields[prefix + key] = text
        }
        for (key, path) in Self.integers {
            guard let value = self[keyPath: path] else { continue }
            guard Self.valid(value, for: key) else { throw Self.invalid }
            if value > 0 { fields[prefix + key] = value }
        }
        if let musicalKey, !musicalKey.isEmpty {
            guard let code = MusicalKey(musicalKey)?.archiveCode else { throw Self.invalid }
            fields[prefix + "key"] = code
        }
        if let seconds = durationSeconds {
            guard Self.valid(seconds, for: "duration") else { throw Self.invalid }
            if seconds / 60 > 0 { fields[prefix + "minutes"] = seconds / 60 }
            if seconds % 60 > 0 { fields[prefix + "seconds"] = seconds % 60 }
        }
        if let pitchSetting {
            fields[prefix + "pitch"] = try Self.pitch(pitchSetting)
        }
        return fields
    }

    private static func pitch(_ text: String?) throws -> String {
        guard let text, let pitch = PitchPipeSetting(rawValue: text) else { throw invalid }
        return pitch.rawValue
    }

    private static func valid(_ text: String) -> Bool {
        !text.isEmpty && !text.utf8.contains(0) && text.utf8.count <= maxTextBytes
    }

    private static func valid(_ value: Int, for key: String) -> Bool {
        switch key {
        case "rating": (0...5).contains(value)
        case "difficulty": (0...3).contains(value)
        case "seconds": (0...59).contains(value)
        case "minutes": (0...Int(Int32.max) / 60).contains(value)
        case "duration": (0...Int(Int32.max)).contains(value)
        case "bpm": (1...Int(Int32.max)).contains(value)
        default: false
        }
    }

    /// A backup may contain fields outside our model. Apply recognized fields
    /// independently and report any others to the existing import summary.
    static func decode(_ fields: [String: PlistValue], backup: Bool) -> (metadata: Self, unmapped: [String]) {
        var result = Self()
        var unmapped: [String] = []
        var duration: [String: Int] = [:]
        let aliases = ["composers": "composer", "genres": "genre", "tags": "keywords",
                       "label": "labels", "musicalkey": "key"]
        let textFields = strings
        let numberFields = integers
        // Prefer a canonical name over a legacy alias, regardless of dictionary order.
        for (name, value) in fields {
            let key = backup ? aliases[name.lowercased()] ?? name.lowercased() : name
            if name != key, fields[key] != nil {
                unmapped.append(name)
            } else if let path = textFields[key] {
                guard let text = value.text(allowArray: backup), valid(text) else {
                    unmapped.append(name)
                    continue
                }
                result[keyPath: path] = text
            } else if backup, key == "key", let text = value.text(allowArray: true), valid(text) {
                result.musicalKey = text
            } else if let number = value.integer(allowReal: backup) {
                if key == "key", let match = MusicalKey(archiveCode: number) {
                    result.musicalKey = match.longName
                } else if !valid(number, for: key) {
                    unmapped.append(name)
                } else if let path = numberFields[key] {
                    result[keyPath: path] = number
                } else if key == "duration", backup {
                    result.durationSeconds = number
                } else if key == "minutes" || key == "seconds" {
                    duration[key] = number
                } else {
                    unmapped.append(name)
                }
            } else {
                unmapped.append(name)
            }
        }
        // Never overwrite a local duration with only the valid part of a malformed one.
        if !duration.isEmpty {
            let total = duration["minutes", default: 0] * 60 + duration["seconds", default: 0]
            if result.durationSeconds == nil, valid(total, for: "duration"),
               !unmapped.contains(where: { ["minutes", "seconds"].contains($0.lowercased()) }) {
                result.durationSeconds = total
            } else {
                unmapped += duration.keys
            }
        }
        return (result, unmapped.sorted())
    }
}

extension ForScoreMetadata {
    /// Restrict metadata to the PDF named in this record. Unknown fields in
    /// shares are rejected, unlike extra fields in a full library backup.
    init(share: [String: PlistValue], filename: String) throws {
        // Two envelope fields, strings, integers, key, pitch and two duration components.
        guard share.count <= Self.strings.count + Self.integers.count + 6 else { throw Self.invalid }
        let prefix = filename + "|"
        var fields: [String: PlistValue] = [:]
        for (name, value) in share where name != "pdfData" && name != prefix + "title" {
            guard name.hasPrefix(prefix) else { throw Self.invalid }
            fields[String(name.dropFirst(prefix.count))] = value
        }
        let pitch = fields.removeValue(forKey: "pitch")
        let decoded = Self.decode(fields, backup: false)
        guard decoded.unmapped.isEmpty else { throw Self.invalid }
        self = decoded.metadata
        if let pitch { pitchSetting = try Self.pitch(pitch.string) }
    }
}

extension PlistValue {
    fileprivate func text(allowArray: Bool) -> String? {
        guard allowArray, let array else { return string }
        let items = array.compactMap(\.string)
        guard items.count == array.count else { return nil }
        return items.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func integer(allowReal: Bool) -> Int? {
        switch self {
        case .int(let number): Int(exactly: number)
        case .real(let number) where allowReal: Int(exactly: number)
        default: nil
        }
    }
}
