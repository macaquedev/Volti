import Foundation

/// Structured settings share the existing pageButton.value text column.
protocol ButtonValue: Codable {}

extension ButtonValue {
    var encoded: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    init?(encoded: String) {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: Data(encoded.utf8)) else { return nil }
        self = decoded
    }
}

/// Store stable database identities. Renaming a score or moving a bookmark
/// must not redirect a saved button to another item with the same title.
struct ButtonDestination: ButtonValue, Equatable {
    let scoreID: Int64
    var bookmarkID: Int64?
    var offset = 0

    func page(in pages: Range<Int>) -> Int? {
        guard (0..<pages.count).contains(offset) else { return nil }
        return pages.lowerBound + offset
    }

    /// Older Go To buttons store a one-based page on the current score.
    static func legacyPage(_ value: String) -> Int? {
        guard let page = Int(value), page > 0 else { return nil }
        return page - 1
    }
}

struct AudioButtonValue: ButtonValue, Equatable {
    var time: Int
    var delay: Int
}

/// Zero keeps the current tempo or starts immediately. Older buttons have no payload.
struct MetronomeButtonValue: ButtonValue, Equatable {
    var tempo: Int = 0
    var delay: Int = 0

    static func read(_ raw: String) -> Self? {
        if raw.isEmpty { return Self() }
        guard let value = Self(encoded: raw), value.tempo >= 0, value.delay >= 0 else { return nil }
        return value
    }
}

struct PitchButtonValue: ButtonValue, Equatable {
    enum Style: String, CaseIterable, Codable, Sendable {
        case `default`, clarinet, piano, tone, strings, horns, continuousTone
    }

    var pitchClass: Int?
    var octaveShift: Int = 0
    var style: Style = .default

    var isValid: Bool {
        guard let pitchClass else { return octaveShift == 0 }
        return (0...11).contains(pitchClass) && (-1...1).contains(octaveShift)
    }

    static func read(_ raw: String) -> Self? {
        if raw.isEmpty { return Self() }
        guard let value = Self(encoded: raw), value.isValid else { return nil }
        return value
    }
}
