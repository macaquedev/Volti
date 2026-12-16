import Foundation

struct ScoreListDerived {
    var visible: [Score] = []
    var sections: [IndexedSection<Score>] = []

    static func make(
        scores: [Score], sort: ScoreSort, recentOnly: Bool, query: String, filter: ScoreFilter, groupsByLetter: Bool
    ) -> ScoreListDerived {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = scores.filter { score in
            filter.matches(score)
                && (trimmed.isEmpty || score.title.localizedCaseInsensitiveContains(trimmed))
        }
        if recentOnly {
            let played = Array(filtered.filter { $0.lastOpenedAt != nil }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }.prefix(5))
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
        return ScoreListDerived(visible: ordered, sections: grouped ? SectionBuilder.sections(from: ordered) : [])
    }
}
