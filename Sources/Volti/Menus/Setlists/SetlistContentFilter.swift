import Foundation

enum FilterCategory: String, CaseIterable, Identifiable, Hashable {
    case composers, genres, tags, labels, setlists

    var id: String { rawValue }

    var title: String {
        switch self {
        case .composers: "Composers"
        case .genres: "Genres"
        case .tags: "Tags"
        case .labels: "Labels"
        case .setlists: "Setlists"
        }
    }

    var emptyName: String { "No \(title)" }

    var segment: SegmentItem<FilterCategory> {
        switch self {
        case .tags: SegmentItem(id: self, image: .overlappingRings, label: title)
        case .setlists: SegmentItem(id: self, symbol: "music.note.list", label: title)
        case .composers: SegmentItem(id: self, symbol: "signature", label: title)
        case .genres: SegmentItem(id: self, symbol: "theatermasks", label: title)
        case .labels: SegmentItem(id: self, symbol: "tag", label: title)
        }
    }
}

enum FilterRule: String, Hashable {
    case contains = "Contains"
    case not = "Not"
}

/// One row of forScore's setlist Filters card: a category, the chosen values and how they match.
struct FilterClause: Identifiable, Hashable {
    let id = UUID()
    var category: FilterCategory
    var values: Set<String>
    var rule: FilterRule

    var summary: String { values.sorted().joined(separator: ", ") }
}

/// Clauses combine with AND; within one clause a score matches when it has any chosen value, or
/// none at all when the "No …" bucket is chosen. Placeholders have no metadata, so filters hide them.
struct SetlistContentFilter: Equatable {
    var clauses: [FilterClause] = []

    var isActive: Bool { !clauses.isEmpty }

    func matches(_ score: Score, setlistTitles: [String]) -> Bool {
        clauses.allSatisfy { clause in
            let held = Self.values(of: score, in: clause.category, setlistTitles: setlistTitles)
            let hit = clause.values.contains { $0 == clause.category.emptyName ? held.isEmpty : held.contains($0) }
            return clause.rule == .contains ? hit : !hit
        }
    }

    static func values(of score: Score, in category: FilterCategory, setlistTitles: [String]) -> [String] {
        switch category {
        case .composers: score.composerList
        case .genres: score.genreList
        case .tags: score.tagList
        case .labels: score.labelList
        case .setlists: setlistTitles
        }
    }
}
