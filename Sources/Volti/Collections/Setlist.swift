import Foundation
import GRDB

struct Setlist: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "setlist"

    var id: Int64?
    var title: String
    var isFolder: Bool
    var parentID: Int64?
    var position: Int
    var createdAt: Date

    /// The captured date may still have submillisecond precision after insertion.
    /// Moving or reordering a list does not change its identity.
    func matchesStoredList(_ row: Setlist) -> Bool {
        id != nil && row.id == id && row.title == title && row.isFolder == isFolder
            && row.createdAt == Date.fromDatabaseValue(createdAt.databaseValue)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct SetlistItem: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "setlistItem"

    var id: Int64?
    var setlistID: Int64
    var scoreID: Int64?
    var placeholderTitle: String?
    var position: Int

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// A mapped index row uses zero-based, inclusive pages of the physical PDF.
/// A missing end creates a Page. Even a one-page Item has an explicit end.
struct BookmarkIndexEntry: Equatable, Sendable {
    var title: String
    var start: Int
    var end: Int?
    var composer: String?
    var genres: String?
    var tags: String?
    var labels: String?
    var reference: String?
    var rating: Int?
    var difficulty: Int?

    var hasMetadata: Bool {
        composer != nil || genres != nil || tags != nil || labels != nil ||
        reference != nil || rating != nil || difficulty != nil
    }
}

struct PageBookmark: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pageBookmark"

    var id: Int64?
    var scoreID: Int64
    var title: String
    var startPage: Int
    var endPage: Int?
    var createdAt: Date

    var isItem: Bool { endPage != nil }

    /// Validate zero-based inclusive bounds. A Page has no explicit end.
    static func isValidRange(start: Int, end: Int?, pageCount: Int) -> Bool {
        let last = end ?? start
        return start >= 0 && last >= start && last < pageCount
    }

    var pageDescription: String {
        guard let endPage, endPage != startPage else { return "Page \(startPage + 1)" }
        return "Pages \(startPage + 1)-\(endPage + 1)"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

extension Array where Element == Setlist {
    /// Recover the full back stack from a saved or searched destination.
    func navigationIDs(to destination: Int64) -> [Int64] {
        let byID = Dictionary(compactMap { list in list.id.map { ($0, list) } }, uniquingKeysWith: { first, _ in first })
        guard var row = byID[destination] else { return [] }
        var ids = [destination]
        var visited: Set<Int64> = [destination]
        while let parent = row.parentID {
            guard visited.insert(parent).inserted, let folder = byID[parent], folder.isFolder else { break }
            ids.append(parent)
            row = folder
        }
        return ids.reversed()
    }
}

extension Array where Element == PageBookmark {
    /// A Page is only a destination. Seek previews describe one matching Item.
    func label(at page: Int, activeBookmarkID: Int64? = nil) -> String? {
        var match: PageBookmark?
        for item in self {
            guard let end = item.endPage, item.startPage <= page, page <= end,
                  !item.title.isEmpty else { continue }
            if let activeBookmarkID, item.id == activeBookmarkID {
                match = item
                break
            }
            if match == nil || item.startPage > (match?.startPage ?? 0) { match = item }
        }
        guard let match else { return nil }
        if match.startPage == match.endPage { return match.title }
        return "\(match.title), page \(page - match.startPage + 1)"
    }
}
