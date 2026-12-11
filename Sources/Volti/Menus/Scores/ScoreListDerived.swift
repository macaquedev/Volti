import Foundation

struct ScoreListDerived {
    var visible: [Score] = []
    var sections: [IndexedSection<Score>] = []

    static func make(scores: [Score], sort: ScoreSort, query: String, groupsByLetter: Bool) -> ScoreListDerived {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty ? scores : scores.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || ($0.composer?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
        let ordered: [Score]
        switch sort {
        case .title:
            ordered = filtered
        case .composer:
            ordered = filtered.sorted { lhs, rhs in
                let left = lhs.composer ?? "\u{10FFFF}", right = rhs.composer ?? "\u{10FFFF}"
                let order = left.localizedStandardCompare(right)
                return order == .orderedSame ? lhs.sortableTitle.localizedStandardCompare(rhs.sortableTitle) == .orderedAscending : order == .orderedAscending
            }
        case .recentlyOpened:
            ordered = filtered.filter { $0.lastOpenedAt != nil }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
        case .dateAdded:
            ordered = filtered.sorted { $0.addedAt > $1.addedAt }
        }
        let sections = sort == .title && trimmed.isEmpty && groupsByLetter ? SectionBuilder.sections(from: ordered) : []
        return ScoreListDerived(visible: ordered, sections: sections)
    }
}
