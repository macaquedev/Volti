import Foundation
import GRDB

struct Score: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "score"

    var id: Int64?
    var filename: String
    var title: String
    var composer: String?
    var pageCount: Int
    var addedAt: Date
    var lastOpenedAt: Date?
    var lastPage: Int
    var sha256: String
    var fileSize: Int64
    var modifiedAt: Date
    var dropboxAccountID: String? = nil
    var dropboxFileID: String? = nil
    var dropboxPath: String? = nil
    var dropboxRev: String? = nil
    var dropboxContentHash: String? = nil
    var dropboxRemoteDeleted: Bool = false

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    var sortableTitle: String { SortKey.title(title) }
}
