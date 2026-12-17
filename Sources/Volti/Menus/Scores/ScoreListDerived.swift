import Foundation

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
        let filtered = scores.filter { score in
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
        let ordered: [Score]
        do {
            switch sort {
            case .title:
                ordered = filtered
            case .newest:
                ordered = filtered.sorted { $0.addedAt > $1.addedAt }
            case .tempo:
                ordered = filtered.sorted { lhs, rhs in
                    switch (lhs.tempo, rhs.tempo) {
                    case let (left?, right?): left == right ? lhs.addedAt > rhs.addedAt : left < right
                    case (.some, nil): true
                    case (nil, .some): false
                    case (nil, nil): lhs.addedAt > rhs.addedAt
                    }
                }
            }
        }
        let grouped = sort == .title && groupsByLetter
        let sections = grouped ? SectionBuilder.sections(from: ordered, ignoreArticles: ignoreArticles) : []
        return ScoreListDerived(visible: ordered, sections: sections)
    }
}
