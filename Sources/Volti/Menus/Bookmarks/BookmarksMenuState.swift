import Foundation
import Observation

enum BookmarksSegment: String, CaseIterable, Identifiable {
    case bookmarks, flags, toc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bookmarks: "Bookmarks"
        case .flags: "Flags"
        case .toc: "TOC"
        }
    }

    var symbol: String {
        switch self {
        case .bookmarks: "book"
        case .flags: "flag"
        case .toc: "list.bullet.rectangle"
        }
    }

    static var items: [SegmentItem<BookmarksSegment>] {
        allCases.map { SegmentItem(id: $0, symbol: $0.symbol, label: $0.title) }
    }
}

@MainActor
@Observable
final class BookmarksMenuState {
    var segment: BookmarksSegment = .bookmarks
}
