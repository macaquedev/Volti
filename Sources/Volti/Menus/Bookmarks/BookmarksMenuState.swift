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
    case page, title, tempo

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .page: "doc"
        case .title: "a.circle"
        case .tempo: "metronome"
        }
    }
}

@MainActor
@Observable
final class BookmarksMenuState {
    var segment: BookmarksSegment = .bookmarks
    var sort: BookmarkSort = .title
    var tocSort: BookmarkSort = .page
    var filter = SetlistContentFilter()
    private var layouts: [BookmarksSegment: ScoreLayout] = [:]

    var layout: ScoreLayout {
        get { layouts[segment] ?? .list }
        set { layouts[segment] = newValue }
    }

    func canEdit(_ chosen: [PageBookmark]) -> Bool {
        chosen.count == 1 || (!chosen.isEmpty && chosen.allSatisfy(\.isItem))
    }

    enum Editor {
        case metadata([Score])
        case card(PageBookmark)
    }

    func editor(for chosen: [PageBookmark], in document: Score,
                entry: (PageBookmark) -> Score?) -> Editor? {
        guard canEdit(chosen), let first = chosen.first, chosen.allSatisfy({ $0.scoreID == document.id }) else { return nil }
        guard first.isItem else { return .card(first) }

        // Resolve every Item again on tap. Never open a partial batch or the parent score.
        var items: [Score] = []
        var ids: Set<Int64> = []
        for bookmark in chosen {
            guard let item = entry(bookmark), let id = item.id, id != document.id, ids.insert(id).inserted,
                  item.isItemBookmark, item.bookmarkID == bookmark.id, item.parentScoreID == document.id,
                  item.sha256 == document.sha256, item.documentAddedAt == document.addedAt else { return nil }
            items.append(item)
        }
        return .metadata(items)
    }

    func visible(_ rows: [PageBookmark], query: String, ignoreArticles: Bool,
                 filter: ScoreFilter, entry: (PageBookmark) -> Score?) -> [PageBookmark] {
        let filtered = rows.filter {
            (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query))
                && (!filter.isActive || filter.matches(entry($0)))
        }
        switch sort {
        case .page: return filtered
        case .title: return SortKey.ordered(filtered, ignoreArticles: ignoreArticles, by: \.title)
        case .tempo:
            // Keep page order for equal or missing tempos.
            return filtered.map { (row: $0, tempo: entry($0)?.tempo ?? Int.max) }
                .sorted { $0.tempo < $1.tempo }.map(\.row)
        }
    }
}
