import Foundation

enum SearchCategory: String, CaseIterable, Identifiable {
    case actions, scores, bookmarks, setlists, annotations, composers, genres, tags, labels

    static let orderKey = "setting.searchOrder"

    static func ordered(_ saved: String) -> [Self] {
        var seen = Set<Self>()
        let preferred = saved.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        return (preferred + allCases).filter { seen.insert($0).inserted }
    }

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .scores: "doc"
        case .composers: "signature"
        case .genres: "theatermasks"
        case .tags: "circle.grid.2x1"
        case .labels: "tag"
        case .setlists: "music.note.list"
        case .bookmarks: "book"
        case .annotations: "pencil"
        case .actions: "bolt"
        }
    }

    var storageKey: String { "search.include.\(rawValue)" }

    var isIncluded: Bool { UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true }
}
