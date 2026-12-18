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
    /// Prefer exact starts. Within overlapping ranges show the most specific recent start.
    func label(at page: Int) -> String? {
        let matches = filter { $0.startPage <= page && page <= ($0.endPage ?? $0.startPage) && !$0.title.isEmpty }
        guard let start = matches.map(\.startPage).max() else { return nil }
        return matches.filter { $0.startPage == start }.map(\.title).joined(separator: " · ")
    }
}
