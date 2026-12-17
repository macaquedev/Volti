import Foundation

struct IndexedSection<Row: Identifiable>: Identifiable {
    let letter: String
    let rows: [Row]
    var id: String { letter }
}

enum SectionBuilder {
    /// Preserve the order of the sorted rows, including a final group for missing values.
    static func orderedGroups<Row: Identifiable>(
        _ rows: [Row], by heading: (Row) -> String
    ) -> [IndexedSection<Row>] {
        var labels: [String] = []
        var groups: [String: [Row]] = [:]
        for row in rows {
            let label = heading(row)
            if groups[label] == nil { labels.append(label) }
            groups[label, default: []].append(row)
        }
        return labels.map { IndexedSection(letter: $0, rows: groups[$0] ?? []) }
    }

    static func sections(
        from scores: [Score], ignoreArticles: Bool
    ) -> [IndexedSection<Score>] {
        Dictionary(grouping: scores) { SortKey.sectionLetter($0.title, ignoreArticles: ignoreArticles) }
            .map { IndexedSection(letter: $0.key, rows: $0.value) }
            .sorted { lhs, rhs in
                if rhs.letter == "#" { return false }
                return lhs.letter == "#" || lhs.letter < rhs.letter
            }
    }
}
