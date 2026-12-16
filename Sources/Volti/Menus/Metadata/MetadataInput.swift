import Foundation

extension MetadataField {
    private static func isDigit(_ character: Character) -> Bool { character.isASCII && character.isNumber }

    /// Duration is entered like a calculator, with the last two digits denoting seconds.
    func editing(_ text: String, previous: String) -> String {
        guard self == .duration || self == .tempo else { return text }
        if text.isEmpty { return "" }
        let digits = String(text.lazy.filter(Self.isDigit).prefix(21))
        guard !digits.isEmpty, digits.count <= 20 else { return previous }
        if self == .tempo { return digits }
        guard digits.count > 2 else { return digits }
        let seconds = digits.suffix(2)
        let rest = digits.dropLast(2)
        let minutes = rest.count > 2 ? "\(rest.dropLast(2)):\(rest.suffix(2))" : String(rest)
        let result = "\(minutes):\(seconds)"
        return MetadataValues.parseDuration(result) != nil || digits.allSatisfy({ $0 == "0" }) ? result : previous
    }

    /// UIKit offsets are UTF-16 positions. Anchor each end of a selection to
    /// the digit on its left so inserting or removing a colon keeps it in place.
    func selection(_ range: Range<Int>, from raw: String, to formatted: String) -> Range<Int> {
        let length = formatted.utf16.count
        guard self == .duration || self == .tempo, !formatted.isEmpty else { return length..<length }
        func offset(_ position: Int) -> Int {
            let prefix = String(decoding: raw.utf16.prefix(position), as: UTF16.self)
            let digits = prefix.lazy.filter(Self.isDigit).prefix(21).count
            guard digits > 0 else { return 0 }
            var count = 0
            for (index, character) in formatted.enumerated() where character != ":" {
                count += 1
                if count == digits { return index + 1 }
            }
            return length
        }
        return offset(range.lowerBound)..<offset(range.upperBound)
    }

    func committed(_ text: String, restoring previous: String) -> String {
        guard !text.isEmpty else { return "" }
        switch self {
        case .duration:
            return MetadataValues.parseDuration(text).map(MetadataValues.formatDuration) ?? previous
        case .tempo:
            guard text.allSatisfy(Self.isDigit) else { return previous }
            let tempo = Int(text) ?? Int.max
            guard tempo > 0 else { return previous }
            return String(min(300, max(28, tempo)))
        default:
            return text
        }
    }
}

extension MetadataValues {
    static func formatDuration(_ seconds: Int) -> String {
        seconds < 60 ? String(seconds) : clockDuration(seconds)
    }

    static func clockDuration(_ seconds: Int) -> String {
        func twoDigits(_ n: Int) -> String { n < 10 ? "0\(n)" : String(n) }
        let seconds = max(0, seconds)
        let minutes = seconds / 60
        let prefix = minutes < 60 ? String(minutes) : "\(minutes / 60):\(twoDigits(minutes % 60))"
        return "\(prefix):\(twoDigits(seconds % 60))"
    }

    static func parseDuration(_ text: String) -> Int? {
        let parts = text.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0
        for part in parts {
            guard let value = Int(part.trimmingCharacters(in: .whitespaces)), value >= 0,
                  total <= (Int.max - value) / 60 else { return nil }
            total = total * 60 + value
        }
        return total > 0 ? total : nil
    }
}

extension Score {
    var displayKey: String { musicalKey.map { MusicalKey($0)?.text ?? $0 } ?? "" }
}
