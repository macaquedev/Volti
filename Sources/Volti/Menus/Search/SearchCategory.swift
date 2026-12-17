import Foundation

enum SearchCategory: String, CaseIterable, Identifiable {
    // Keep the existing preference keys when combining scores and bookmarks.
    case items = "scores", text = "annotations", composers, genres, tags, labels, setlists, actions

    static let orderKey = "setting.searchOrder"
    static let bookmarkTextKey = "setting.bookmarkTextSearch"

    static func ordered(_ saved: String) -> [Self] {
        var seen = Set<Self>()
        let preferred = saved.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        return (preferred + allCases).filter { seen.insert($0).inserted }
    }

    /// Prefix matches come before substring and metadata matches. Preserve
    /// category priority and library ordering within each of the two groups.
    static func ranked<Hit>(_ hits: [Hit], matching query: String, title: (Hit) -> String) -> [Hit] {
        var first: [Hit] = []
        var other: [Hit] = []
        for hit in hits {
            if title(hit).range(of: query, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil {
                first.append(hit)
            } else {
                other.append(hit)
            }
        }
        return first + other
    }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .items: "Items"
        case .text: "Text"
        default: rawValue.capitalized
        }
    }

    var storageKey: String { "search.include.\(rawValue)" }
    var isIncluded: Bool { UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true }
}
