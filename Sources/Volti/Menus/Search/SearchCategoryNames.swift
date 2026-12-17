import Foundation

/// Search may include Page and hidden Item entries. Only listed scores supply category names.
struct SearchRows {
    let scores: [Score]
    let categories: [Score]?

    init(listed: @autoclosure () -> [Score], expanded: [Score]?, includeCategories: Bool, isFiltering: Bool,
         includes: (Score) -> Bool) {
        func filtered(_ rows: [Score]) -> [Score] { isFiltering ? rows.filter(includes) : rows }
        if let expanded {
            scores = filtered(expanded)
            categories = includeCategories ? filtered(listed()) : nil
        } else {
            scores = filtered(listed())
            categories = includeCategories ? scores : nil
        }
    }
}

/// Per-panel cache of sorted names. Search still builds hits and actions from the live library.
@MainActor
final class SearchCategoryNames {
    private var source: [Score] = []
    private var ignoreArticles = true
    private var locale = Locale.current
    private var names: [FilterCategory: [String]] = [:]

    func prepare(for scores: [Score], ignoreArticles: Bool) {
        let current = Locale.current
        if self.ignoreArticles != ignoreArticles || locale != current || !source.elementsEqual(scores, by: {
            $0.composer == $1.composer && $0.genres == $1.genres && $0.tags == $1.tags && $0.labels == $1.labels
        }) {
            self.ignoreArticles = ignoreArticles
            names.removeAll()
            locale = current
        }
        source = scores
    }

    func names(for category: FilterCategory) -> [String] {
        if let cached = names[category] { return cached }
        let prepared = category.rows(in: source, empty: .hidden, ignoreArticles: ignoreArticles).map(\.name)
        names[category] = prepared
        return prepared
    }
}
