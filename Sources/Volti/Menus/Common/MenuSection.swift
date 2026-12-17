import Foundation

struct IndexedSection<Row: Identifiable>: Identifiable {
    let letter: String
    let rows: [Row]
    var id: String { letter }
}

enum SectionBuilder {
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
