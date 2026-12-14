import SwiftUI

struct IndexedSection<Row: Identifiable>: Identifiable {
    let letter: String
    let rows: [Row]
    var id: String { letter }
}

enum SectionBuilder {
    static func sections(from scores: [Score]) -> [IndexedSection<Score>] {
        var order: [String] = []
        var grouped: [String: [Score]] = [:]
        for score in scores {
            let letter = SortKey.sectionLetter(score.title)
            if grouped[letter] == nil { order.append(letter) }
            grouped[letter, default: []].append(score)
        }
        let letters = order.sorted { lhs, rhs in
            if lhs == "#" { return true }
            if rhs == "#" { return false }
            return lhs < rhs
        }
        return letters.map { IndexedSection(letter: $0, rows: grouped[$0] ?? []) }
    }
}
