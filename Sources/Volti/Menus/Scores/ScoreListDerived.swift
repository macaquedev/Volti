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
                && (trimmed.isEmpty
                    || score.title.localizedCaseInsensitiveContains(trimmed)
                    || (score.composer?.localizedCaseInsensitiveContains(trimmed) ?? false))
        }
        let ordered: [Score]
        if recentOnly {
            ordered = filtered.filter { $0.lastOpenedAt != nil }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
        } else {
            switch sort {
            case .title:
                ordered = filtered
            case .newest:
                ordered = filtered.sorted { $0.addedAt > $1.addedAt }
            case .tempo:
                ordered = filtered.sorted { lhs, rhs in
                    switch (lhs.tempo, rhs.tempo) {
                    case let (left?, right?): left == right ? lhs.sortableTitle < rhs.sortableTitle : left < right
                    case (.some, nil): true
                    case (nil, .some): false
                    case (nil, nil): lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle) == .orderedAscending
                    }
                }
            }
        }
        let grouped = !recentOnly && sort == .title && groupsByLetter
        return ScoreListDerived(visible: ordered, sections: grouped ? SectionBuilder.sections(from: ordered) : [])
    }
}
