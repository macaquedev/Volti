import Foundation
import Observation

enum BookmarksSegment: String, CaseIterable, Identifiable {
    case bookmarks, flags, indexes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bookmarks: "Bookmarks"
        case .flags: "Flags"
        case .indexes: "Indexes"
        }
    }

    var symbol: String {
        switch self {
        case .bookmarks: "book"
        case .flags: "flag"
        case .indexes: "list.bullet.rectangle"
        }
    }

    static var items: [SegmentItem<BookmarksSegment>] {
        allCases.map { SegmentItem(id: $0, symbol: $0.symbol, label: $0.title) }
    }
}

enum BookmarkSort: String, CaseIterable, Identifiable {
    case page, title

    var id: String { rawValue }
    var title: String { self == .page ? "Page" : "Title" }
    var symbol: String { self == .page ? "doc" : "a.circle" }
}

@MainActor
@Observable
final class BookmarksMenuState {
    var segment: BookmarksSegment = .bookmarks
    var sort: BookmarkSort = .title
}
