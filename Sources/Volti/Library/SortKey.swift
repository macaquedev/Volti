import Foundation

enum SortKey {
    private static let leadingArticles = ["the ", "a ", "an "]

    static func preference(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static var ignoreArticles: Bool { preference(SettingsKeys.ignoreArticles) }

    static func ordered(_ scores: [Score], ignoreArticles: Bool) -> [Score] {
        ordered(scores, ignoreArticles: ignoreArticles, by: \.title)
    }

    /// Compute each key once. Distinct titles can share a smart key, and
    /// identical titles keep their input order (including repeated pieces).
    static func ordered<Row>(
        _ rows: [Row], ignoreArticles: Bool, by name: (Row) -> String,
        tieBreak: (Row, Row) -> Bool = { _, _ in false }
    ) -> [Row] {
        let prepared = rows.map { row in
            let raw = name(row)
            return (key: title(raw, ignoreArticles: ignoreArticles), raw: raw, row: row)
        }
        return prepared.sorted { lhs, rhs in
            let order = lhs.key.localizedStandardCompare(rhs.key)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.raw != rhs.raw {
                let original = lhs.raw.localizedStandardCompare(rhs.raw)
                return original == .orderedSame ? lhs.raw < rhs.raw : original == .orderedAscending
            }
            return tieBreak(lhs.row, rhs.row)
        }.map(\.row)
    }

    static func title(_ title: String, ignoreArticles: Bool = SortKey.ignoreArticles) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ignoreArticles else { return trimmed }
        let lowered = trimmed.lowercased()
        for article in leadingArticles where lowered.hasPrefix(article) {
            return trimmed.dropFirst(article.count).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    static func sectionLetter(_ title: String, ignoreArticles: Bool = SortKey.ignoreArticles) -> String {
        guard let first = SortKey.title(title, ignoreArticles: ignoreArticles)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .uppercased().first, first.isLetter else { return "#" }
        return String(first)
    }
}
