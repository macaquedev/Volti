import Foundation
import GRDB

struct ScoreLibrary: Identifiable, Hashable, Sendable, Decodable, FetchableRecord, TableRecord {
    static let databaseTableName = "scoreLibrary"
    let id: Int64
    let title: String
    let position: Int

    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("score-libraries") { db in
            try db.execute(sql: """
                CREATE TABLE scoreLibrary (
                    id INTEGER PRIMARY KEY,
                    title TEXT NOT NULL,
                    position INTEGER NOT NULL
                );
                CREATE TABLE activeLibrary (
                    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
                    libraryID INTEGER NOT NULL REFERENCES scoreLibrary(id) ON DELETE CASCADE
                );
                """)
            for kind in LibraryMember.allCases {
                try kind.create(in: db)
            }
        }
    }

    fileprivate static func name(_ title: String) throws -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.empty }
        return name
    }

    fileprivate func validate(in db: Database) throws {
        guard try Self.fetchOne(db, key: id) == self else { throw LibraryError.stale }
    }

    fileprivate static func ordered(in db: Database) throws -> [Self] {
        try order(Column("position"), Column("id")).fetchAll(db)
    }
}

private enum LibraryError: LocalizedError {
    case stale, empty
    var errorDescription: String? {
        switch self {
        case .stale: "The library or selection changed. Please select it again."
        case .empty: "Enter a library name."
        }
    }
}

/// All Libraries is the absence of a selection, never a named row.
struct LibrarySnapshot: Sendable, Equatable {
    static let titleOrderKey = "library.titleOrder"
    var libraries: [ScoreLibrary] = []
    var scores: [Int64: Set<Int64>] = [:]
    var setlists: [Int64: Set<Int64>] = [:]
    // Only named libraries count placeholders. All Libraries counts scores.
    var placeholderCounts: [Int64: Int] = [:]
    var activeID: Int64?

    func libraryID(forSetlist id: Int64?) -> Int64? {
        guard let id else { return nil }
        return setlists.first { $0.value.contains(id) }?.key
    }

    static func load(_ db: Database) throws -> Self {
        let rows = try Row.fetchCursor(db, sql: "SELECT libraryID, COUNT(*) FROM library_placeholder GROUP BY libraryID")
        var counts: [Int64: Int] = [:]
        while let row = try rows.next() { counts[row[0]] = row[1] }
        return try Self(
            libraries: ScoreLibrary.ordered(in: db),
            scores: LibraryMember.score.members(in: db),
            setlists: LibraryMember.setlist.members(in: db),
            placeholderCounts: counts,
            activeID: Int64.fetchOne(db, sql: "SELECT libraryID FROM activeLibrary"))
    }
}

// All SQL identifiers below are fixed by the schema, never user input.
private enum LibraryMember: String, CaseIterable {
    case score, setlist, placeholder
    var table: String { "library_" + rawValue }

    func create(in db: Database) throws {
        // A placeholder belongs to its occurrence, never its title or position.
        // UNION avoids adding it twice when the list and active library agree.
        let source = self == .placeholder ? "setlistItem" : rawValue
        let condition = self == .placeholder ? "WHEN NEW.scoreID IS NULL AND NEW.placeholderTitle IS NOT NULL" : ""
        let owner = self == .placeholder
            ? "UNION SELECT libraryID, NEW.id FROM library_setlist WHERE itemID = NEW.setlistID" : ""
        // Inserts cover scanner, clone, importer and editor. Reassociating
        // an existing document updates its row and retains its assignments.
        try db.execute(sql: """
            CREATE TABLE \(table) (
                libraryID INTEGER NOT NULL REFERENCES scoreLibrary(id) ON DELETE CASCADE,
                itemID INTEGER NOT NULL REFERENCES \(source)(id) ON DELETE CASCADE,
                PRIMARY KEY (libraryID, itemID)
            );
            CREATE \(self == .setlist ? "UNIQUE " : "")INDEX \(table)_item ON \(table)(itemID);
            CREATE TRIGGER \(table)_add AFTER INSERT ON \(source) \(condition)
            BEGIN
                INSERT INTO \(table)(libraryID, itemID) SELECT libraryID, NEW.id FROM activeLibrary \(owner);
            END;
            """)
    }

    func members(in db: Database) throws -> [Int64: Set<Int64>] {
        var result: [Int64: Set<Int64>] = [:]
        let cursor = try Row.fetchCursor(db, sql: "SELECT libraryID, itemID FROM \(table)")
        while let row = try cursor.next() {
            result[row[0], default: []].insert(row[1])
        }
        return result
    }

    func set(_ included: Bool, item: Int64, library: Int64, in db: Database,
             openingMembers: Set<Int64>? = nil) throws {
        let sql = included
            ? "INSERT OR IGNORE INTO \(table)(libraryID, itemID) VALUES (?, ?)"
            : "DELETE FROM \(table) WHERE libraryID = ? AND itemID = ?"
        try db.execute(sql: sql, arguments: [library, item])
        // Removing a physical score also unfiles its Page and Item entries,
        // including links created by a setlist. A no-op must leave an
        // independent bookmark assignment alone.
        if self == .score, !included, db.changesCount == 1 {
            let removed = try Int64.fetchAll(db, sql: """
                DELETE FROM library_score WHERE libraryID = ?
                    AND itemID IN (SELECT id FROM score WHERE parentScoreID = ?)
                RETURNING itemID
                """, arguments: [library, item])
            // Setlist Info can file a child without changing the parent's
            // own assignments. Roll back the entire draft if that happened.
            if let openingMembers, !openingMembers.isSuperset(of: removed) { throw LibraryError.stale }
        }
    }
}

extension ScoreStore {
    @discardableResult
    func createLibrary(title: String) async throws -> ScoreLibrary {
        let name = try ScoreLibrary.name(title)
        return try await dbQueue.write { db in
            // Independent libraries on two branches of a restored backup must
            // not acquire the same identity merely by being created in order.
            let id = Int64.random(in: 1...Int64.max)
            let position = try Int.fetchOne(db, sql: "SELECT MAX(position) + 1 FROM scoreLibrary") ?? 0
            try db.execute(sql: "INSERT INTO scoreLibrary(id, title, position) VALUES (?, ?, ?)",
                           arguments: [id, name, position])
            return ScoreLibrary(id: id, title: name, position: position)
        }
    }

    func renameLibrary(_ library: ScoreLibrary, to title: String) async throws {
        let name = try ScoreLibrary.name(title)
        try await dbQueue.write { db in
            try library.validate(in: db)
            try db.execute(sql: "UPDATE scoreLibrary SET title = ? WHERE id = ?", arguments: [name, library.id])
        }
    }

    func deleteLibrary(_ library: ScoreLibrary) async throws {
        try await deleteLibraries([library])
    }

    func deleteLibraries(_ libraries: [ScoreLibrary]) async throws {
        try await dbQueue.write { db in
            for library in libraries {
                try library.validate(in: db)
                try db.execute(sql: "DELETE FROM scoreLibrary WHERE id = ?", arguments: [library.id])
            }
        }
    }

    func selectLibrary(_ library: ScoreLibrary?) async throws {
        try await dbQueue.write { db in
            try library?.validate(in: db)
            try db.execute(sql: "DELETE FROM activeLibrary")
            if let library {
                try db.execute(sql: "INSERT INTO activeLibrary VALUES (1, ?)", arguments: [library.id])
            }
        }
    }

    func reorderLibraries(_ ordered: [ScoreLibrary]) async throws {
        try await dbQueue.write { db in
            let current = try ScoreLibrary.ordered(in: db)
            guard current.count == ordered.count, Set(current) == Set(ordered) else { throw LibraryError.stale }
            for (index, library) in ordered.enumerated() where library.position != index {
                try db.execute(sql: "UPDATE scoreLibrary SET position = ? WHERE id = ?", arguments: [index, library.id])
            }
        }
    }

    func setMembership(in library: ScoreLibrary, scores: [Score], included: Bool) async throws {
        try await dbQueue.write { db in
            try library.validate(in: db)
            for score in scores {
                try LibraryMember.score.set(included, item: score.libraryItemID(in: db), library: library.id, in: db)
            }
        }
    }
}

private extension Score {
    func libraryItemID(in db: Database) throws -> Int64 {
        // The Libraries editor is physical-only. A stale mixed draft must
        // never change a parent's assignments via one of its bookmarks.
        guard !isBookmark, let id = try currentDocument(in: db).id else { throw LibraryError.stale }
        return id
    }
}

/// Only the explicit checkmark after a named library was deselected may
/// detach occurrences. Keep the editor's initial snapshot, including lists
/// outside the active library. Never reconstruct intent from live rows.
struct LibraryRemovalPlan: Sendable {
    let scores: [Score]
    let membership: LibrarySnapshot
    let entries: [Score]
    let lists: [Setlist]
    let items: [SetlistItem]

    fileprivate func detach(owner: Int64, from libraries: Set<Int64>, in db: Database) throws {
        guard scores.count == 1, try scores[0].libraryItemID(in: db) == owner else { throw LibraryError.stale }
        let current = try LibrarySnapshot.load(db)
        guard current.activeID == membership.activeID else { throw LibraryError.stale }

        let children = entries.filter { $0.parentScoreID == owner }
        let childIDs = Set(children.compactMap(\.id))
        let available = try Score.availableEntries.filter(Column("parentScoreID") == owner).fetchCount(db)
        guard available == childIDs.count else { throw LibraryError.stale }
        for child in children { _ = try child.currentDocument(in: db) }
        let family = childIDs.union([owner])
        let allChildren = try Int64.fetchAll(db, sql: "SELECT id FROM score WHERE parentScoreID = ?", arguments: [owner])
        let unavailable = Set(allChildren).subtracting(childIDs)

        var listIDs = Set<Int64>()
        for id in libraries {
            guard let library = membership.libraries.first(where: { $0.id == id }),
                  current.libraries.contains(library),
                  let before = membership.scores[id], before.contains(owner),
                  before.intersection(family) == current.scores[id]?.intersection(family),
                  before.isDisjoint(with: unavailable),
                  current.scores[id]?.isDisjoint(with: unavailable) == true,
                  membership.setlists[id] == current.setlists[id] else { throw LibraryError.stale }
            listIDs.formUnion(membership.setlists[id] ?? [])
        }
        guard !listIDs.isEmpty else { return }
        let targets = lists.filter { $0.id.map(listIDs.contains) == true }
        let liveLists = try Setlist.fetchAll(db, keys: Array(listIDs))
        guard targets.count == listIDs.count, Set(targets) == Set(liveLists) else { throw LibraryError.stale }

        let rows = items.filter { listIDs.contains($0.setlistID) }
        let liveRows = try SetlistItem.filter(listIDs.contains(Column("setlistID"))).fetchAll(db)
        guard Set(rows) == Set(liveRows), unavailable.isDisjoint(with: rows.compactMap(\.scoreID))
        else { throw LibraryError.stale }
        let removable = rows.filter { row in
            guard let scoreID = row.scoreID else { return false }
            return family.contains(scoreID)
        }
        let keys = removable.compactMap(\.id)
        guard keys.count == removable.count, try SetlistItem.deleteAll(db, keys: keys) == keys.count
        else { throw LibraryError.stale }
    }
}

/// Full assignments by score ID. An absent desired key leaves that score
/// untouched. An empty set removes all assignments.
struct LibraryEdits: Sendable {
    let original: [Int64: Set<Int64>]
    let desired: [Int64: Set<Int64>]
    let openingMembers: [Int64: Set<Int64>]
    var removalPlan: LibraryRemovalPlan? = nil

    func apply(in db: Database, scores: [Score]) throws {
        let ids = try scores.map { try $0.libraryItemID(in: db) }
        let kind = LibraryMember.score
        guard db.isInsideTransaction, Set(desired.keys).isSubset(of: ids) else { throw LibraryError.stale }
        for (id, after) in desired {
            guard let before = original[id] else { throw LibraryError.stale }
            guard before != after else { continue }
            let current = try Set(Int64.fetchAll(db, sql: "SELECT libraryID FROM \(kind.table) WHERE itemID = ?",
                                                arguments: [id]))
            let removed = before.subtracting(after)
            if current == after && (removalPlan == nil || removed.isEmpty) { continue }
            guard current == before else { throw LibraryError.stale }
            if let removalPlan, !removed.isEmpty {
                guard ids.count == 1 else { throw LibraryError.stale }
                try removalPlan.detach(owner: id, from: removed, in: db)
            }
            for library in removed {
                try kind.set(false, item: id, library: library, in: db, openingMembers: openingMembers[library] ?? [])
            }
            for library in after.subtracting(before) {
                guard try ScoreLibrary.exists(db, key: library) else { throw LibraryError.stale }
                try kind.set(true, item: id, library: library, in: db)
            }
        }
    }
}

extension LibrarySnapshot {
    func destination(for list: Setlist) -> SetlistDestination {
        SetlistDestination(list: list, activeID: activeID, ownerID: libraryID(forSetlist: list.id))
    }
}

/// Nil change means leave each list alone. A change with nil libraryID
/// explicitly removes its assignment, without removing any score assignments.
struct SetlistLibraryChange: Sendable {
    let original: LibrarySnapshot
    let libraryID: Int64?

    fileprivate func apply(to lists: [Setlist], in db: Database) throws {
        if let libraryID {
            guard let target = original.libraries.first(where: { $0.id == libraryID }) else { throw LibraryError.stale }
            try target.validate(in: db)
        }
        for list in lists {
            guard let id = list.id else { throw LibraryError.stale }
            let current = try CollectionsStore.libraryID(forSetlist: id, in: db)
            guard current == original.libraryID(forSetlist: id) else { throw LibraryError.stale }
            guard current != libraryID else { continue }
            if let current {
                try LibraryMember.setlist.set(false, item: id, library: current, in: db)
            }
            guard let libraryID else { continue }
            try LibraryMember.setlist.set(true, item: id, library: libraryID, in: db)
            try CollectionsStore.fileSetlistScores(id, in: db)
            try db.execute(sql: """
                INSERT OR IGNORE INTO library_placeholder(libraryID, itemID)
                SELECT ?, id FROM setlistItem WHERE setlistID = ? AND scoreID IS NULL AND placeholderTitle IS NOT NULL
                """, arguments: [libraryID, id])
        }
    }
}

extension CollectionsStore {
    /// File all directly referenced scores, including unavailable ones, with the current owner.
    /// Only explicit library assignment and share import do this, not ordinary list edits.
    static func fileSetlistScores(_ listID: Int64, in db: Database) throws {
        try db.execute(sql: """
            INSERT OR IGNORE INTO library_score(libraryID, itemID)
            SELECT owner.libraryID, item.scoreID
            FROM library_setlist owner JOIN setlistItem item ON item.setlistID = owner.itemID
            WHERE owner.itemID = ? AND item.scoreID IS NOT NULL
            """, arguments: [listID])
    }

    func editSetlists(_ lists: [Setlist], title: String?, parentID: Int64?,
                      libraryChange: SetlistLibraryChange?) async throws {
        try await editSetlists(lists, title: title, parentID: parentID) { db in
            try libraryChange?.apply(to: lists, in: db)
        }
    }
}
