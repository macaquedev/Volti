import Foundation
import GRDB

struct CollectionsStore: Sendable {
    let dbQueue: DatabaseQueue

    @discardableResult
    func createSetlist(title: String, isFolder: Bool = false, parentID: Int64? = nil, atTop: Bool = false, scoreIDs: [Int64] = []) async throws -> Setlist {
        try await dbQueue.write { db in
            let list = try Self.insert(title, folder: isFolder, parent: parentID, atTop: atTop, db: db)
            if let id = list.id, !isFolder, !scoreIDs.isEmpty {
                try Self.append(scoreIDs: scoreIDs, to: id, db: db)
            }
            return list
        }
    }

    private static func insert(_ title: String, folder: Bool, parent: Int64?, atTop: Bool, db: Database) throws -> Setlist {
        let sql = atTop ? "SELECT MIN(position) - 1 FROM setlist" : "SELECT MAX(position) + 1 FROM setlist"
        let position = try Int.fetchOne(db, sql: sql) ?? 0
        var row = Setlist(id: nil, title: title, isFolder: folder, parentID: parent, position: position, createdAt: Date())
        try row.insert(db)
        return row
    }

    func editSetlists(_ ids: [Int64], title: String?, parentID: Int64?, newFolder: String?) async throws {
        guard !ids.isEmpty else { return }
        try await dbQueue.write { db in
            let destination = try newFolder.map {
                try Self.insert($0, folder: true, parent: nil, atTop: false, db: db).id
            } ?? parentID
            var next = try Int.fetchOne(db, sql: "SELECT MAX(position) + 1 FROM setlist") ?? 0
            for id in ids {
                guard var row = try Setlist.fetchOne(db, key: id) else { continue }
                if ids.count == 1, let title, !title.isEmpty { row.title = title }
                if !row.isFolder, row.parentID != destination {
                    row.parentID = destination
                    row.position = next
                    next += 1
                }
                try row.update(db)
            }
        }
    }

    func deleteSetlists(ids: [Int64]) async throws {
        try await dbQueue.write { db in _ = try Setlist.deleteAll(db, keys: ids) }
    }

    func duplicateSetlist(_ setlist: Setlist) async throws {
        guard let sourceID = setlist.id else { return }
        try await dbQueue.write { db in
            var copy = setlist
            copy.id = nil
            copy.title = "\(setlist.title) copy"
            copy.createdAt = Date()
            try db.execute(sql: "UPDATE setlist SET position = position + 1 WHERE parentID IS ? AND position > ?",
                           arguments: [copy.parentID, copy.position])
            copy.position += 1
            try copy.insert(db)
            for item in try SetlistItem.filter(Column("setlistID") == sourceID).fetchAll(db) {
                var clone = item
                clone.id = nil
                clone.setlistID = copy.id ?? 0
                try clone.insert(db)
            }
        }
    }

    func reorderSetlists(_ orderedIDs: [Int64]) async throws {
        try await dbQueue.write { db in
            for (position, id) in orderedIDs.enumerated() {
                try db.execute(sql: "UPDATE setlist SET position = ? WHERE id = ?", arguments: [position, id])
            }
        }
    }

    func append(scoreIDs: [Int64], to setlistID: Int64) async throws {
        try await dbQueue.write { db in
            try Self.append(scoreIDs: scoreIDs, to: setlistID, db: db)
        }
    }

    private static func append(scoreIDs: [Int64], to setlistID: Int64, db: Database) throws {
        var next = try Self.nextPosition(in: setlistID, db)
        for scoreID in scoreIDs {
            var item = SetlistItem(id: nil, setlistID: setlistID, scoreID: scoreID, placeholderTitle: nil, position: next)
            try item.insert(db)
            next += 1
        }
    }

    func appendPlaceholder(_ title: String, to setlistID: Int64) async throws {
        try await dbQueue.write { db in
            var item = SetlistItem(
                id: nil, setlistID: setlistID, scoreID: nil, placeholderTitle: title,
                position: try Self.nextPosition(in: setlistID, db))
            try item.insert(db)
        }
    }

    func remove(scoreIDs: [Int64], from setlistID: Int64) async throws {
        try await dbQueue.write { db in
            _ = try SetlistItem
                .filter(Column("setlistID") == setlistID && scoreIDs.contains(Column("scoreID")))
                .deleteAll(db)
        }
    }

    func replaceItems(in setlistID: Int64, with entries: [(scoreID: Int64?, placeholderTitle: String?)]) async throws {
        try await dbQueue.write { db in
            _ = try SetlistItem.filter(Column("setlistID") == setlistID).deleteAll(db)
            for (position, entry) in entries.enumerated() {
                var item = SetlistItem(
                    id: nil, setlistID: setlistID, scoreID: entry.scoreID,
                    placeholderTitle: entry.placeholderTitle, position: position)
                try item.insert(db)
            }
        }
    }

    func removeItems(ids: [Int64]) async throws {
        try await dbQueue.write { db in _ = try SetlistItem.deleteAll(db, keys: ids) }
    }

    func reorderItems(_ orderedIDs: [Int64]) async throws {
        try await dbQueue.write { db in
            for (position, id) in orderedIDs.enumerated() {
                try db.execute(sql: "UPDATE setlistItem SET position = ? WHERE id = ?", arguments: [position, id])
            }
        }
    }

    func addBookmark(scoreID: Int64, title: String, startPage: Int, endPage: Int?) async throws {
        try await dbQueue.write { db in
            var bookmark = PageBookmark(
                id: nil, scoreID: scoreID, title: title, startPage: startPage, endPage: endPage, createdAt: Date())
            try bookmark.insert(db)
        }
    }

    func updateBookmark(_ bookmark: PageBookmark) async throws {
        try await dbQueue.write { db in try bookmark.update(db) }
    }

    func deleteBookmarks(ids: [Int64]) async throws {
        try await dbQueue.write { db in _ = try PageBookmark.deleteAll(db, keys: ids) }
    }

    private static func nextPosition(in setlistID: Int64, _ db: Database) throws -> Int {
        try Int.fetchOne(
            db, sql: "SELECT COALESCE(MAX(position), -1) + 1 FROM setlistItem WHERE setlistID = ?",
            arguments: [setlistID]) ?? 0
    }
}
