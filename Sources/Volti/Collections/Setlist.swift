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

struct PageBookmark: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pageBookmark"

    var id: Int64?
    var scoreID: Int64
    var title: String
    var startPage: Int
    var endPage: Int?
    var createdAt: Date

    var isItem: Bool { endPage != nil }

    var pageDescription: String {
        guard let endPage, endPage != startPage else { return "Page \(startPage + 1)" }
        return "Pages \(startPage + 1)-\(endPage + 1)"
    }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
