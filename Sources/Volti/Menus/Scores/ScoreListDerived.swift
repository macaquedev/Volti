import Foundation

extension ScoreSort {
    /// A search narrows rows without changing the library's choice of sort fields.
    static func available(in scores: [Score]) -> Set<ScoreSort> {
        var fields: Set<ScoreSort> = [.title, .newest, .tempo]
        for score in scores {
            if score.rating > 0 { fields.insert(.rating) }
            if score.difficulty > 0 { fields.insert(.difficulty) }
            if (score.durationSeconds ?? 0) > 0 { fields.insert(.duration) }
            if !fields.contains(.reference), referenceText(score) != nil { fields.insert(.reference) }
            if !fields.contains(.key), parsedKey(score) != nil { fields.insert(.key) }
            if fields.count == allCases.count { break }
        }
        return fields
    }

    func choices(in available: Set<Self>) -> [Self] {
        Self.allCases.filter { $0 == self || available.contains($0) }
    }

    var usesDots: Bool { self == .rating || self == .difficulty }

    /// Scores arrive in title order. Other callers can preserve manual order
    /// for ties, repeated scores and placeholders by projecting each row once.
    func ordered<Row>(_ rows: [Row], score: (Row) -> Score?) -> [Row] {
        func sorted<Key>(_ key: (Score) -> Key?, by precedes: (Key, Key) -> Bool) -> [Row] {
            rows.map { (row: $0, key: score($0).flatMap(key)) }.sorted { lhs, rhs in
                switch (lhs.key, rhs.key) {
                case let (left?, right?): precedes(left, right)
                case (.some, nil): true
                case (nil, _): false
                }
            }.map(\.row)
        }

        switch self {
        case .title: return rows
        case .newest: return sorted({ $0.addedAt }, by: >)
        case .reference:
            return sorted(Self.referenceText) { $0.localizedStandardCompare($1) == .orderedAscending }
        case .rating: return sorted({ $0.rating > 0 ? $0.rating : nil }, by: >)
        case .difficulty: return sorted({ $0.difficulty > 0 ? $0.difficulty : nil }, by: >)
        case .key: return sorted({ Self.parsedKey($0)?.archiveCode }, by: <)
        case .tempo: return sorted({ ($0.tempo ?? 0) > 0 ? $0.tempo : nil }, by: <)
        case .duration: return sorted({ ($0.durationSeconds ?? 0) > 0 ? $0.durationSeconds : nil }, by: <)
        }
    }

    private static func referenceText(_ score: Score) -> String? {
        guard let text = score.reference?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    private static func parsedKey(_ score: Score) -> MusicalKey? {
        guard let text = score.musicalKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              let key = MusicalKey(text), key.archiveCode != nil else { return nil }
        return key
    }

    var groupsMetadata: Bool {
        switch self {
        case .reference, .rating, .difficulty, .key: true
        case .title, .newest, .tempo, .duration: false
        }
    }

    func sectionHeading(for score: Score?) -> String? {
        switch self {
        case .title, .newest, .tempo, .duration: return nil
        case .reference:
            guard let text = score.flatMap(Self.referenceText) else { return "×" }
            return SortKey.sectionLetter(text, ignoreArticles: false)
        case .rating, .difficulty:
            let count = self == .rating ? min(score?.rating ?? 0, 5) : min(score?.difficulty ?? 0, 3)
            return count > 0 ? String(repeating: self == .rating ? "★" : "●", count: count) : "×"
        case .key:
            return score.flatMap(Self.parsedKey)?.text.replacingOccurrences(of: "m", with: " m") ?? "×"
        }
    }

    func sections<Row: Identifiable>(for rows: [Row], score: (Row) -> Score?) -> [IndexedSection<Row>] {
        guard groupsMetadata else { return [] }
        let sections = SectionBuilder.orderedGroups(rows) { sectionHeading(for: score($0)) ?? "×" }
        return sections.count == 1 && sections.first?.letter == "×" ? [] : sections
    }
}

extension Array where Element == Score {
    func recentlyPlayed(excluding current: Int64? = nil, limit: Int = 5) -> [Score] {
        let played = filter { $0.lastOpenedAt != nil && (current == nil || $0.id != current) }
        return Array(played.sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            .prefix(Swift.max(0, limit)))
    }
}

struct ScoreListDerived {
    var visible: [Score] = []
    var sections: [IndexedSection<Score>] = []

    /// Group titles using the same preference snapshot that ordered the rows.
    static func make(
        scores: [Score], sort: ScoreSort, recentOnly: Bool, query: String, filter: ScoreFilter,
        groupsByLetter: Bool, ignoreArticles: Bool
    ) -> ScoreListDerived {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty && !filter.isActive ? scores : scores.filter { score in
            filter.matches(score)
                && (trimmed.isEmpty || score.title.localizedCaseInsensitiveContains(trimmed))
        }
        if recentOnly {
            let played = filtered.recentlyPlayed()
            let added = Array(filtered.sorted { $0.addedAt > $1.addedAt }.prefix(10))
            let groups = [("Recently Played", played), ("Recently Added", added), ("Now Playing", filtered)]
                .filter { !$0.1.isEmpty }
                .map { IndexedSection(letter: $0.0, rows: $0.1) }
            return ScoreListDerived(visible: filtered, sections: groups)
        }
        let ordered = sort.ordered(filtered, score: { $0 })
        var sections: [IndexedSection<Score>] = []
        if groupsByLetter && sort == .title {
            sections = SectionBuilder.sections(from: ordered, ignoreArticles: ignoreArticles)
        } else if groupsByLetter {
            sections = sort.sections(for: ordered, score: { $0 })
        }
        return ScoreListDerived(visible: sections.isEmpty ? ordered : sections.flatMap(\.rows), sections: sections)
    }
}
