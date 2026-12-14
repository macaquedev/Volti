import GRDB

/// A jump from a point on one page to a point on another. Coordinates are fractions of the page, origin top-left.
struct PageLink: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pageLink"

    var id: Int64?
    var scoreID: Int64
    var fromPage: Int
    var fromX: Double
    var fromY: Double
    var toPage: Int
    var toX: Double
    var toY: Double

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
