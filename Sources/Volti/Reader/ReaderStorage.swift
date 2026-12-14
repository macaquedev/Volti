import Foundation
import GRDB

struct ReaderStorage: Sendable {
    let dbQueue: DatabaseQueue
    let pdfSync: PDFAnnotationSync

    func flaggedPages(scoreID: Int64) async throws -> Set<Int> {
        try await dbQueue.read { db in
            Set(try Int.fetchAll(db, sql: "SELECT page FROM pageFlag WHERE scoreID = ?", arguments: [scoreID]))
        }
    }

    func setFlag(_ isFlagged: Bool, page: Int, scoreID: Int64) async throws {
        try await dbQueue.write { db in
            if isFlagged {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO pageFlag (scoreID, page, createdAt) VALUES (?, ?, ?)",
                    arguments: [scoreID, page, Date()])
            } else {
                try db.execute(sql: "DELETE FROM pageFlag WHERE scoreID = ? AND page = ?", arguments: [scoreID, page])
            }
        }
    }

    func links(scoreID: Int64) async throws -> [PageLink] {
        try await dbQueue.read { db in try PageLink.filter(Column("scoreID") == scoreID).order(Column("id")).fetchAll(db) }
    }

    func add(_ link: PageLink) async throws {
        try await dbQueue.write { db in var link = link; try link.insert(db) }
    }

    func deleteLink(id: Int64) async throws {
        _ = try await dbQueue.write { db in try PageLink.deleteOne(db, key: id) }
    }
}
