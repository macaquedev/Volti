import Foundation

enum FilterCategory: String, CaseIterable, Identifiable, Hashable {
    case composers, genres, tags, labels, setlists

    var id: String { rawValue }

    private static let setlistDescriptor = MetadataDescriptor("Setlists", "music.note.list")
    private var field: MetadataField? { MetadataField(rawValue: rawValue) }

    var descriptor: MetadataDescriptor { descriptor(using: .shared) }
    var title: String { descriptor.title }

    func descriptor(using properties: MetadataProperties) -> MetadataDescriptor {
        guard let field else { return Self.setlistDescriptor }
        return properties.descriptor(for: field)
    }

    // Membership keys must not observe or depend on the user's display overrides.
    var emptyName: String { "No \(field?.defaultDescriptor.defaultTitle ?? Self.setlistDescriptor.defaultTitle)" }

    func values(of score: Score, setlistTitles: [String] = []) -> [String] {
        switch self {
        case .composers: score.composerList
        case .genres: score.genreList
        case .tags: score.tagList
        case .labels: score.labelList
        case .setlists: setlistTitles
        }
    }

    /// The picker omits the empty group, Scores sorts it with the names,
    /// and Filters pins it above the names.
    enum EmptyGroup { case hidden, alphabetical, first }

    func rows(
        in scores: some Sequence<Score>, empty: EmptyGroup, query: String = "",
        ignoreArticles: Bool = true, setlistTitlesByScore: [Int64: [String]] = [:]
    ) -> [(name: String, count: Int)] {
        let emptyName = self.emptyName
        var counts: [String: Int] = [:]
        for score in scores {
            let held = values(of: score, setlistTitles: setlistTitlesByScore[score.id ?? 0] ?? [])
            if held.isEmpty && empty != .hidden { counts[emptyName, default: 0] += 1 }
            for value in held { counts[value, default: 0] += 1 }
        }
        let pinned = empty == .first ? counts.removeValue(forKey: emptyName) : nil
        func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }
        let filtered = counts.compactMap { matches($0.key) ? (name: $0.key, count: $0.value) : nil }
        var rows = SortKey.ordered(filtered, ignoreArticles: ignoreArticles, by: { $0.name })
        if let pinned, matches(emptyName) { rows.insert((emptyName, pinned), at: 0) }
        return rows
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

    func summary(ignoreArticles: Bool) -> String {
        SortKey.ordered(Array(values), ignoreArticles: ignoreArticles, by: { $0 }).joined(separator: ", ")
    }
}

/// Clauses combine with AND; within one clause a score matches when it has any chosen value, or
/// none at all when the "No …" bucket is chosen. Placeholders have no metadata, so filters hide them.
struct SetlistContentFilter: Equatable {
    var clauses: [FilterClause] = []

    var isActive: Bool { !clauses.isEmpty }

    func matches(_ score: Score, setlistTitles: [String]) -> Bool {
        clauses.allSatisfy { clause in
            let held = clause.category.values(of: score, setlistTitles: setlistTitles)
            // Probe the selected set once per held value. The empty-group key is reserved.
            let hit = held.isEmpty
                ? clause.values.contains(clause.category.emptyName)
                : held.contains { clause.values.contains($0) && $0 != clause.category.emptyName }
            return clause.rule == .contains ? hit : !hit
        }
    }
}
