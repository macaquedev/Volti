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

    func buttons(scoreID: Int64) async throws -> [PageButton] {
        try await dbQueue.read { db in try PageButton.filter(Column("scoreID") == scoreID).order(Column("id")).fetchAll(db) }
    }

    func add(_ button: PageButton) async throws {
        try await dbQueue.write { db in var button = button; try button.insert(db) }
    }

    func deleteButton(id: Int64) async throws {
        _ = try await dbQueue.write { db in try PageButton.deleteOne(db, key: id) }
    }

    func adjustments(scoreID: Int64) async throws -> PageAdjustments {
        try await dbQueue.read { db in
            var result = PageAdjustments()
            for row in try PageCrop.filter(Column("scoreID") == scoreID).fetchAll(db) {
                if !PageCrop.isFull(row.rect) { result.crops[row.page] = row.rect }
                if row.angle != 0 { result.angles[row.page] = row.angle }
                if let split = row.split { result.splits[row.page] = split }
            }
            return result
        }
    }

    /// Replaces the score's adjustments; pages absent from them are shown whole.
    func setAdjustments(_ adjustments: PageAdjustments, scoreID: Int64) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: "DELETE FROM pageCrop WHERE scoreID = ?", arguments: [scoreID])
            let pages = Set(adjustments.crops.keys).union(adjustments.angles.keys).union(adjustments.splits.keys)
            for page in pages {
                let rect = adjustments.crops[page] ?? PageCrop.full
                try PageCrop(
                    scoreID: scoreID, page: page, x: rect.minX, y: rect.minY, width: rect.width, height: rect.height,
                    angle: adjustments.angles[page] ?? 0, split: adjustments.splits[page]).insert(db)
            }
        }
    }
}
