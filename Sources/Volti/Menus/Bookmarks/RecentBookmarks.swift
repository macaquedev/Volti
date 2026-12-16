import Foundation

/// A bookmark can be opened repeatedly without switching scores, so score.lastOpenedAt
/// cannot represent the time that the bookmark was used.
enum RecentBookmarks {
    private static let key = "recentBookmarkDates"

    static func record(_ bookmark: PageBookmark) {
        guard let keyForItem = identifier(bookmark) else { return }
        var dates = UserDefaults.standard.dictionary(forKey: key) as? [String: Date] ?? [:]
        dates[keyForItem] = Date()
        let newest = dates.sorted { $0.value > $1.value }.prefix(100)
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) }), forKey: key)
    }

    static func dates(for bookmarks: [PageBookmark]) -> [(PageBookmark, Date)] {
        let dates = UserDefaults.standard.dictionary(forKey: key) as? [String: Date] ?? [:]
        return bookmarks.compactMap { bookmark in
            guard let id = identifier(bookmark), let date = dates[id] else { return nil }
            return (bookmark, date)
        }
    }

    private static func identifier(_ bookmark: PageBookmark) -> String? {
        bookmark.id.map { "\(bookmark.scoreID)-\($0)-\(Int(bookmark.createdAt.timeIntervalSince1970))" }
    }
}
