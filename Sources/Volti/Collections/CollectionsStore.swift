import Foundation
import GRDB

/// Captured before prompting. Overwrite must still target the same setlist
/// and occurrences in the same library context at commit.
struct ShareListSnapshot: Equatable, Sendable {
    let destination: SetlistDestination
    let items: [SetlistItem]

    var list: Setlist { destination.list }
}

/// Capture before an editor or queued action can outlive its destination.
/// In All Libraries a list can change owners without changing the active scope.
struct SetlistDestination: Equatable, Sendable {
    let list: Setlist
    let activeID: Int64?
    let ownerID: Int64?
}

/// Capture visible lists and their occurrences when the Info draft opens.
struct SetlistMembershipEdits: Sendable {
    let destinations: [SetlistDestination]
    let items: [SetlistItem]
    var changes: [Int64: Bool] = [:]
}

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

    /// Swipe Rename only changes the title. A folder move or reorder while
    /// the alert was open must not be overwritten by its older snapshot.
    func renameSetlist(_ list: Setlist, to name: String) async throws {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != list.title else { return }
        guard let id = list.id else { throw ItemError.stale }
        try await dbQueue.write { db in
            let target = Setlist.filter(Column("id") == id && Column("title") == list.title)
            guard let row = try target.fetchOne(db), list.matchesStoredList(row),
                  try target.updateAll(db, Column("title").set(to: title)) == 1 else { throw ItemError.stale }
        }
    }

    func editSetlists(_ lists: [Setlist], title: String?, parentID: Int64?,
                      applying change: @escaping @Sendable (Database) throws -> Void = { _ in }) async throws {
        guard let first = lists.first else { return }
        try await dbQueue.write { db in
            let moving = first.parentID != parentID
            if moving, let parentID, try Setlist.fetchOne(db, key: parentID)?.isFolder != true {
                throw ItemError.stale
            }
            var next = try Int.fetchOne(db, sql: "SELECT MAX(position) + 1 FROM setlist") ?? 0
            for list in lists {
                var row = try Self.currentSetlist(list, in: db)
                let original = row
                if lists.count == 1, let title, !title.isEmpty { row.title = title }
                // A library-only edit must not flatten a mixed folder selection.
                if moving, !row.isFolder, row.parentID != parentID {
                    row.parentID = parentID
                    row.position = next
                    next += 1
                }
                if row != original { try row.update(db) }
            }
            try change(db)
        }
    }

    private static func currentSetlist(_ list: Setlist, activeID: Int64? = nil, in db: Database) throws -> Setlist {
        guard let id = list.id, let row = try Setlist.fetchOne(db, key: id),
              list.matchesStoredList(row), row.parentID == list.parentID
        else { throw ItemError.stale }
        if let activeID, try libraryID(forSetlist: id, in: db) != activeID { throw ItemError.stale }
        return row
    }

    static func libraryID(forSetlist id: Int64, in db: Database) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT libraryID FROM library_setlist WHERE itemID = ?", arguments: [id])
    }

    private static func activeLibraryID(in db: Database) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT libraryID FROM activeLibrary")
    }

    static func requireActiveLibrary(_ activeID: Int64?, in db: Database) throws {
        guard try activeLibraryID(in: db) == activeID else { throw ItemError.stale }
    }

    /// A folder can become nonempty between displaying the row and swiping.
    func deleteSingle(_ list: Setlist, activeID: Int64?) async throws -> Bool {
        try await delete([list], activeID: activeID, confirmed: false)
    }

    /// Called only after confirming deletion of the selection, including folder contents.
    func deleteSetlists(_ lists: [Setlist], activeID: Int64?) async throws {
        _ = try await delete(lists, activeID: activeID, confirmed: true)
    }

    private func delete(_ lists: [Setlist], activeID: Int64?, confirmed: Bool) async throws -> Bool {
        let ids = lists.compactMap(\.id)
        guard !ids.isEmpty, Set(ids).count == lists.count else { throw ItemError.invalid }
        return try await dbQueue.write { db in
            try Self.requireActiveLibrary(activeID, in: db)
            for list in lists { _ = try Self.currentSetlist(list, in: db) }
            // Foreign keys cascade recursively, even through folders shown only
            // for navigation. Every affected row must belong to this library.
            if let activeID {
                let hidden: SQLRequest<Bool> = """
                    WITH RECURSIVE affected(id) AS (
                        SELECT id FROM setlist WHERE id IN \(ids)
                        UNION
                        SELECT s.id FROM setlist s JOIN affected a ON s.parentID = a.id
                    )
                    SELECT EXISTS (
                        SELECT 1 FROM affected a WHERE NOT EXISTS (
                            SELECT 1 FROM library_setlist WHERE itemID = a.id AND libraryID = \(activeID)
                        )
                    )
                    """
                guard try hidden.fetchOne(db) == false else { throw ItemError.outsideLibrary }
            }
            if !confirmed, try Setlist.filter(Column("parentID") == ids[0]).fetchCount(db) > 0 { return false }
            _ = try Setlist.deleteAll(db, keys: ids)
            return true
        }
    }

    struct SetlistCopy: Sendable {
        let title: String
        let items: [SetlistItem]
    }

    static func availableTitle(_ title: String, alwaysNumber: Bool, in db: Database) throws -> String {
        let names = Set(try String.fetchAll(db, sql: "SELECT title FROM setlist").map { $0.lowercased() })
        if !alwaysNumber && !names.contains(title.lowercased()) { return title }
        return numberedTitle(title, excluding: names)
    }

    static func numberedTitle(_ title: String, after number: Int = 1, excluding names: Set<String>) -> String {
        var suffix = number
        repeat { suffix = suffix == .max ? 2 : suffix + 1 }
        while names.contains("\(title) \(suffix)".lowercased())
        return "\(title) \(suffix)"
    }

    /// Duplicate reads the current contents. Paste uses the snapshot captured at Copy.
    /// Both insert immediately after the menu's target in its current manual order.
    func duplicateSetlist(_ target: Setlist, from clipboard: SetlistCopy? = nil, activeID: Int64? = nil) async throws {
        guard let id = target.id else { throw ItemError.stale }
        try await dbQueue.write { db in
            try Self.requireActiveLibrary(activeID, in: db)
            let current = try Self.currentSetlist(target, activeID: activeID, in: db)
            var siblings = try Self.siblingIDs(in: current.parentID, db: db)
            guard !current.isFolder, let index = siblings.firstIndex(of: id) else { throw ItemError.stale }
            let source = try clipboard ?? SetlistCopy(title: current.title, items: Self.orderedItems(in: id, db: db))
            let title = try Self.availableTitle(source.title, alwaysNumber: true, in: db)
            let copy = try Self.insert(title, folder: false, parent: current.parentID, atTop: false, db: db)
            guard let copyID = copy.id else { throw ItemError.invalid }
            siblings.insert(copyID, at: index + 1)
            try Self.writeOrder(siblings, db: db)
            try Self.writeItems(source.items, in: copyID, copyingSetlist: true, db: db)
        }
    }

    /// Only permute the slots occupied by visible siblings. An ordered
    /// subsequence check also rejects stale drags and rows from other folders.
    private static func siblingOrder(_ all: [Int64], replacing displayed: [Int64], with ordered: [Int64]) throws -> [Int64] {
        let visible = Set(displayed)
        guard visible.count == displayed.count, ordered.count == displayed.count,
              Set(ordered) == visible else { throw ItemError.invalid }
        guard all.filter(visible.contains) == displayed else { throw ItemError.stale }
        let replacements = Dictionary(uniqueKeysWithValues: zip(displayed, ordered))
        return all.map { replacements[$0] ?? $0 }
    }

    func reorderSetlists(in parentID: Int64?, replacing displayed: [Int64], with ordered: [Int64],
                         siblings: [Setlist], activeID: Int64?) async throws {
        let ids = siblings.compactMap(\.id)
        let result = try Self.siblingOrder(ids, replacing: displayed, with: ordered)
        try await dbQueue.write { db in
            try Self.requireActiveLibrary(activeID, in: db)
            guard try Self.siblings(in: parentID).fetchAll(db) == siblings else { throw ItemError.stale }
            if let activeID {
                let members = try Set(Int64.fetchAll(db, sql: "SELECT itemID FROM library_setlist WHERE libraryID = ?",
                                                     arguments: [activeID]))
                guard ids.filter(members.contains) == displayed else { throw ItemError.stale }
            } else if displayed != ids { throw ItemError.stale }

            // Sparse positions are common after deletes. Do not renumber
            // invisible siblings when filling the remaining slots.
            let slots = siblings.map(\.position)
            let filtered = displayed.count != ids.count
            guard !filtered || Set(slots).count == slots.count else { throw ItemError.stale }
            try Self.writeOrder(result, positions: filtered ? slots : nil, db: db)
        }
    }

    private static func siblings(in parentID: Int64?) -> QueryInterfaceRequest<Setlist> {
        Setlist.filter(Column("parentID") == parentID).order(Column("position"), Column("id"))
    }

    private static func siblingIDs(in parentID: Int64?, db: Database) throws -> [Int64] {
        try Int64.fetchAll(db, siblings(in: parentID).select(Column("id")))
    }

    private static func writeOrder(_ ids: [Int64], positions: [Int]? = nil, db: Database) throws {
        for (index, id) in ids.enumerated() {
            let position = positions?[index] ?? index
            try db.execute(sql: "UPDATE setlist SET position = ? WHERE id = ? AND position != ?",
                           arguments: [position, id, position])
        }
    }

    private static func requireUnchangedScope(_ target: SetlistDestination, in db: Database) throws {
        try requireActiveLibrary(target.activeID, in: db)
        guard let id = target.list.id, try libraryID(forSetlist: id, in: db) == target.ownerID else {
            throw ItemError.stale
        }
    }

    private static func destinationID(_ target: SetlistDestination, in db: Database) throws -> Int64 {
        guard let id = target.list.id, !target.list.isFolder,
              target.activeID == nil || target.activeID == target.ownerID else { throw ItemError.stale }
        try requireUnchangedScope(target, in: db)
        _ = try currentSetlist(target.list, in: db)
        return id
    }

    func append(scoreIDs: [Int64], to target: SetlistDestination) async throws {
        try await dbQueue.write { db in
            try Self.append(scoreIDs: scoreIDs, to: Self.destinationID(target, in: db), db: db)
        }
    }

    enum ItemError: LocalizedError {
        case stale, unavailable, invalid, outsideLibrary

        var errorDescription: String? {
            switch self {
            case .stale: "This setlist changed while you were editing. Reopen it to see the latest items."
            case .outsideLibrary: "This selection includes setlists or folders outside the current library. Switch to All Libraries to review them before deleting."
            case .unavailable: "A score in this selection is no longer available."
            case .invalid: "The setlist contains an invalid item."
            }
        }
    }

    private static func append(scoreIDs: [Int64], to setlistID: Int64, db: Database) throws {
        let rows = scoreIDs.map { SetlistItem(setlistID: setlistID, scoreID: $0, position: 0) }
        try writeItems(rows, in: setlistID, db: db)
    }

    func appendPlaceholder(_ title: String, to setlistID: Int64) async throws {
        let row = SetlistItem(setlistID: setlistID, placeholderTitle: title, position: 0)
        try await dbQueue.write { db in
            try Self.writeItems([row], in: setlistID, db: db)
        }
    }

    /// Clipboard rows are snapshots. Cut may already have removed the source item.
    func paste(_ items: [SetlistItem], into target: SetlistDestination) async throws {
        try await dbQueue.write { db in
            try Self.writeItems(items, in: Self.destinationID(target, in: db), db: db)
        }
    }

    /// Existing rows in the draft are untouched snapshots, in their new order.
    /// Additions and replacements have no ID. Repeated score IDs are independent items.
    func saveItems(in target: SetlistDestination, replacing original: [SetlistItem], with draft: [SetlistItem]) async throws {
        try await dbQueue.write { db in
            try Self.writeItems(draft, in: Self.destinationID(target, in: db), replacing: original, db: db)
        }
    }

    private static func writeItems(_ rows: [SetlistItem], in setlistID: Int64,
                                   replacing original: [SetlistItem]? = nil, copyingSetlist: Bool = false, db: Database) throws {
        guard try Setlist.fetchOne(db, key: setlistID)?.isFolder == false else { throw ItemError.stale }
        var remaining: [Int64: SetlistItem] = [:]
        let start: Int
        if let original {
            let current = try SetlistItem.filter(Column("setlistID") == setlistID).fetchAll(db)
            guard current.count == original.count, Set(current) == Set(original) else { throw ItemError.stale }
            for row in current {
                guard let id = row.id else { throw ItemError.invalid }
                remaining[id] = row
            }
            start = 0
        } else {
            start = try nextPosition(in: setlistID, db)
        }

        // Retained editor rows already passed the snapshot check. A complete
        // copy may also keep missing, trashed or temporarily out-of-range entries.
        let candidates = copyingSetlist ? Score.all() : Score.availableEntries
        let ids = Array(Set(rows.lazy.filter { original == nil || $0.id == nil }.compactMap(\.scoreID)))
        var available = Set<Int64>()
        // Reserve a binding for the page count in availableEntries.
        let width = max(1, db.maximumStatementArgumentCount - 1)
        for offset in stride(from: 0, to: ids.count, by: width) {
            let batch = ids[offset...].prefix(width)
            let query = candidates.filter(batch.contains(Column("id"))).select(Column("id"))
            available.formUnion(try Int64.fetchAll(db, query))
        }

        for (offset, row) in rows.enumerated() {
            let position = start + offset
            guard original == nil || row.setlistID == setlistID else { throw ItemError.invalid }
            if original != nil, let id = row.id {
                guard remaining.removeValue(forKey: id) == row else { throw ItemError.invalid }
                if row.position != position {
                    try db.execute(sql: "UPDATE setlistItem SET position = ? WHERE id = ?", arguments: [position, id])
                }
                continue
            }
            if let scoreID = row.scoreID {
                guard row.placeholderTitle == nil else { throw ItemError.invalid }
                guard available.contains(scoreID) else { throw ItemError.unavailable }
            } else if row.placeholderTitle == nil {
                throw ItemError.invalid
            }
            var added = row
            added.id = nil
            added.setlistID = setlistID
            added.position = position
            try added.insert(db)
        }
        try SetlistItem.deleteAll(db, keys: Array(remaining.keys))
    }

    /// Apply additions but defer verified removals until library detachment
    /// has checked the same opening rows. An add to a departing list conflicts
    /// with that snapshot and rolls back the entire transaction.
    static func stageMembership(_ draft: SetlistMembershipEdits, scoreIDs: [Int64], in db: Database) throws -> [Int64] {
        guard !draft.changes.isEmpty else { return [] }
        var removals: [Int64] = []
        guard db.isInsideTransaction, !scoreIDs.isEmpty else { throw ItemError.invalid }
        let selected = Set(scoreIDs)
        func occurrences(_ items: [SetlistItem]) throws -> [Int64: Int64] {
            var result: [Int64: Int64] = [:]
            for row in items {
                guard let scoreID = row.scoreID, selected.contains(scoreID) else { continue }
                guard let id = row.id, result.updateValue(scoreID, forKey: id) == nil else { throw ItemError.invalid }
            }
            return result
        }
        let before = Dictionary(grouping: draft.items.lazy.filter { draft.changes[$0.setlistID] != nil }, by: \.setlistID)
        var pending = draft.changes
        for target in draft.destinations {
            guard let id = target.list.id, let include = pending.removeValue(forKey: id) else { continue }
            _ = try destinationID(target, in: db)
            let rows = try SetlistItem.filter(Column("setlistID") == id).fetchAll(db)
            let current = try occurrences(rows)
            guard try occurrences(before[id] ?? []) == current else { throw ItemError.stale }
            if include {
                var members = Set(current.values)
                let additions = scoreIDs.filter { members.insert($0).inserted }
                try append(scoreIDs: additions, to: id, db: db)
            } else {
                removals.append(contentsOf: current.keys)
            }
        }
        guard pending.isEmpty else { throw ItemError.stale }
        return removals
    }

    private static func orderedItems(in id: Int64, db: Database) throws -> [SetlistItem] {
        try SetlistItem.filter(Column("setlistID") == id).order(Column("position"), Column("id")).fetchAll(db)
    }

    private static func matchingLists(named title: String) -> QueryInterfaceRequest<Setlist> {
        Setlist.filter(Column("isFolder") == false && Column("title").collating(.unicodeCompare) == title)
    }

    /// A title alone cannot identify which of two namesakes to overwrite.
    private static func uniqueList(named title: String, in db: Database) throws -> Setlist? {
        let matches = try matchingLists(named: title).limit(2).fetchAll(db)
        return matches.count == 1 ? matches.first : nil
    }

    static func shareList(named title: String, in db: Database) throws -> ShareListSnapshot? {
        guard let list = try uniqueList(named: title, in: db), let id = list.id else { return nil }
        let destination = try SetlistDestination(list: list, activeID: activeLibraryID(in: db),
                                                 ownerID: libraryID(forSetlist: id, in: db))
        return try ShareListSnapshot(destination: destination, items: orderedItems(in: id, db: db))
    }

    /// Keep the backup title check, creation and contents atomic so a failed import can be retried.
    func importSetlistIfAbsent(
        title: String, entries: [(scoreID: Int64?, placeholderTitle: String?)],
        validate: @escaping @Sendable (Database) throws -> Void = { _ in }
    ) async throws -> Bool {
        try await dbQueue.write { db in
            guard try Self.matchingLists(named: title).fetchOne(db) == nil else { return false }
            try validate(db)
            _ = try Self.insertImportedSetlist(title: title, entries: entries, in: db)
            return true
        }
    }

    static func insertImportedSetlist(
        title: String, entries: [(scoreID: Int64?, placeholderTitle: String?)],
        replacing original: ShareListSnapshot? = nil, in db: Database
    ) throws -> Setlist {
        guard db.isInsideTransaction else { throw ItemError.invalid }
        let list: Setlist
        if let original {
            // Archive matching is global. Validate the exact row and its scope, even outside the active library.
            try requireUnchangedScope(original.destination, in: db)
            guard try uniqueList(named: title, in: db) == original.list else { throw ItemError.stale }
            list = original.list
        } else {
            list = try Self.insert(title, folder: false, parent: nil, atTop: false, db: db)
        }
        guard let setlistID = list.id else { throw ItemError.invalid }
        let rows = entries.map {
            SetlistItem(setlistID: setlistID, scoreID: $0.scoreID, placeholderTitle: $0.placeholderTitle, position: 0)
        }
        try Self.writeItems(rows, in: setlistID, replacing: original?.items, db: db)
        return list
    }

    /// A reorder preserves the occurrence. Moving to a different list,
    /// replacing the score or changing a cue must invalidate a pending removal.
    func removeItems(_ items: [SetlistItem], from target: SetlistDestination) async throws {
        guard !items.isEmpty else { return }
        try await dbQueue.write { db in
            let listID = try Self.destinationID(target, in: db)
            let remove = try db.cachedStatement(sql: """
                DELETE FROM setlistItem
                WHERE id = ? AND setlistID = ? AND scoreID IS ? AND placeholderTitle IS ?
                """)
            for item in items {
                guard let id = item.id, item.setlistID == listID else { throw ItemError.stale }
                try remove.execute(arguments: [id, listID, item.scoreID, item.placeholderTitle])
                guard db.changesCount == 1 else { throw ItemError.stale }
            }
        }
    }

    /// Rows retain their original positions. The editor checks the full snapshot
    /// independent of array order, then uses array order to assign new positions.
    func reorderItems(_ ordered: [SetlistItem], in target: SetlistDestination) async throws {
        guard !ordered.isEmpty else { return }
        try await saveItems(in: target, replacing: ordered, with: ordered)
    }

    enum BookmarkError: LocalizedError {
        case stale, invalidRange, invalidTitle, unsupportedMetadata

        var errorDescription: String? {
            switch self {
            case .stale: "This bookmark or its score changed. Reopen it and try again."
            case .invalidRange: "Choose pages within the score."
            case .invalidTitle: "Each bookmark needs a title."
            case .unsupportedMetadata: "This index includes metadata that cannot be imported."
            }
        }
    }

    static func requireBookmarkAccess(to scoreID: Int64, editing ids: [Int64], in db: Database) throws {
        guard let visible = try restrictedBookmarkIDs(for: scoreID, in: db) else { return }
        guard !visible.isEmpty, visible.isSuperset(of: ids) else { throw BookmarkError.stale }
    }

    /// nil means the whole document is visible. A child-only assignment
    /// grants access to those bookmarks without exposing their siblings.
    static func restrictedBookmarkIDs(for scoreID: Int64, in db: Database) throws -> Set<Int64>? {
        guard let library = try activeLibraryID(in: db) else { return nil }
        if try Int64.fetchOne(db, sql: "SELECT itemID FROM library_score WHERE libraryID = ? AND itemID = ?",
                              arguments: [library, scoreID]) != nil { return nil }

        return try Set(Int64.fetchAll(db, sql: """
            SELECT s.bookmarkID FROM score s JOIN library_score l ON l.itemID = s.id
            WHERE l.libraryID = ? AND s.parentScoreID = ? AND s.bookmarkID IS NOT NULL
                AND s.deletedAt IS NULL AND s.missingFilename IS NULL AND s.pageCount > 0
            """, arguments: [library, scoreID]))
    }

    private static func checkBookmarkRange(_ bookmark: PageBookmark, pageCount count: Int) throws {
        guard PageBookmark.isValidRange(start: bookmark.startPage, end: bookmark.endPage, pageCount: count) else {
            throw BookmarkError.invalidRange
        }
    }

    private static func currentBookmarkIDs(_ bookmarks: [PageBookmark], in db: Database) throws -> [Int64] {
        let ids = bookmarks.compactMap(\.id)
        guard ids.count == bookmarks.count,
              Set(try PageBookmark.fetchAll(db, keys: ids)) == Set(bookmarks) else { throw BookmarkError.stale }
        return ids
    }

    /// A replacement has no matching count. Zero is a valid match for deleting
    /// dormant bookmarks, even though a reader cannot open the document.
    private static func matchingParentPageCount(for document: AnnotationDocument, editing ids: [Int64],
                                                in db: Database) throws -> Int? {
        let parent = Score.available.filter(Column("id") == document.scoreID)
            .select(Column("pageCount"), Column("sha256"), Column("addedAt"))
        guard let row = try Row.fetchOne(db, parent),
              let count: Int = try row.decode(forColumn: "pageCount") else { throw BookmarkError.stale }
        try requireBookmarkAccess(to: document.scoreID, editing: ids, in: db)
        let current = AnnotationDocument(scoreID: document.scoreID, sha256: try row.decode(forColumn: "sha256"),
                                         addedAt: try row.decode(forColumn: "addedAt"))
        return current == document ? count : nil
    }

    private static func bookmarkPageCount(for document: AnnotationDocument, editing ids: [Int64] = [],
                                          in db: Database) throws -> Int {
        guard let count = try matchingParentPageCount(for: document, editing: ids, in: db), count > 0 else {
            throw ReaderStorage.Conflict.score
        }
        return count
    }

    private static func bookmarkSelection(_ bookmarks: [PageBookmark], for document: AnnotationDocument,
                                          activeID: Int64?, in db: Database) throws -> [Int64] {
        guard try activeLibraryID(in: db) == activeID,
              bookmarks.allSatisfy({ $0.scoreID == document.scoreID }) else { throw BookmarkError.stale }
        let ids = try currentBookmarkIDs(bookmarks, in: db)
        guard Set(ids).count == ids.count else { throw BookmarkError.stale }
        return ids
    }

    static func validateBookmarkClones(_ bookmarks: [PageBookmark], for document: AnnotationDocument,
                                       activeID: Int64?, in db: Database) throws {
        let ids = try bookmarkSelection(bookmarks, for: document, activeID: activeID, in: db)
        let count = try bookmarkPageCount(for: document, editing: ids, in: db)
        for bookmark in bookmarks { try checkBookmarkRange(bookmark, pageCount: count) }
    }

    func importBookmarks(_ entries: [(title: String, page: Int)], for document: AnnotationDocument) async throws {
        try await importBookmarkRanges(entries.map {
            BookmarkIndexEntry(title: $0.title, start: $0.page, end: nil)
        }, for: document)
    }

    /// A table of contents or mapped index describes one physical PDF revision.
    /// Keep the entire import atomic so a failed retry never duplicates a prefix.
    func importBookmarkRanges(_ entries: [BookmarkIndexEntry], for document: AnnotationDocument) async throws {
        guard !entries.isEmpty else { return }
        try await dbQueue.write { db in
            let id = document.scoreID
            let count = try Self.bookmarkPageCount(for: document, in: db)
            for entry in entries {
                guard !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !entry.title.contains("\0") else { throw BookmarkError.invalidTitle }
                var bookmark = PageBookmark(id: nil, scoreID: id, title: entry.title,
                                            startPage: entry.start, endPage: entry.end, createdAt: Date())
                try Self.checkBookmarkRange(bookmark, pageCount: count)
                try bookmark.insert(db)
                if entry.hasMetadata {
                    try Self.importMetadata(entry, for: bookmark, in: db)
                }
            }
        }
    }

    private static func importMetadata(_ entry: BookmarkIndexEntry, for bookmark: PageBookmark, in db: Database) throws {
        let fields = [entry.composer, entry.genres, entry.tags, entry.labels, entry.reference]
        guard bookmark.isItem, (0...5).contains(entry.rating ?? 0), (0...3).contains(entry.difficulty ?? 0),
              fields.compactMap({ $0 }).allSatisfy({
                  !$0.contains("\0") && !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else { throw BookmarkError.unsupportedMetadata }

        // bookmark_create copied the parent's metadata. Override only mapped
        // values on the new Item, including explicit zero ratings and difficulty.
        guard let id = bookmark.id else { throw BookmarkError.stale }
        try db.execute(sql: """
            UPDATE score SET composer = coalesce(?, composer), genres = coalesce(?, genres),
                tags = coalesce(?, tags), labels = coalesce(?, labels), reference = coalesce(?, reference),
                rating = coalesce(?, rating), difficulty = coalesce(?, difficulty)
            WHERE bookmarkID = ? AND parentScoreID = ? AND bookmarkEnd IS NOT NULL
            """, arguments: [entry.composer, entry.genres, entry.tags, entry.labels, entry.reference,
                             entry.rating, entry.difficulty, id, bookmark.scoreID])
        guard db.changesCount == 1 else { throw BookmarkError.stale }
    }

    /// A draft describes pages in the physical PDF that was open when editing began.
    func saveBookmark(_ original: PageBookmark?, for document: AnnotationDocument,
                      title: String, startPage: Int, endPage: Int?) async throws {
        let scoreID = document.scoreID
        try await dbQueue.write { db in
            var editing: [Int64] = []
            if let original {
                guard original.scoreID == scoreID else { throw BookmarkError.stale }
                editing = try Self.currentBookmarkIDs([original], in: db)
            }
            let count = try Self.bookmarkPageCount(for: document, editing: editing, in: db)
            var bookmark = PageBookmark(id: original?.id, scoreID: scoreID, title: title,
                                        startPage: startPage, endPage: endPage, createdAt: original?.createdAt ?? Date())
            try Self.checkBookmarkRange(bookmark, pageCount: count)
            if original == nil {
                try bookmark.insert(db)
                // Manual Pages and Items keep the parent's categories, but
                // start without its reference or score-specific values.
                guard let id = bookmark.id else { throw BookmarkError.stale }
                try db.execute(sql: """
                    UPDATE score SET reference = NULL, rating = 0, difficulty = 0,
                        durationSeconds = NULL, tempo = NULL, musicalKey = NULL
                    WHERE bookmarkID = ? AND parentScoreID = ?
                    """, arguments: [id, scoreID])
                guard db.changesCount == 1 else { throw BookmarkError.stale }
            } else {
                try bookmark.update(db)
            }
        }
    }

    func deleteBookmarks(_ bookmarks: [PageBookmark], for document: AnnotationDocument, activeID: Int64?) async throws {
        guard !bookmarks.isEmpty else { return }
        try await dbQueue.write { db in
            let ids = try Self.bookmarkSelection(bookmarks, for: document, activeID: activeID, in: db)
            guard try Self.matchingParentPageCount(for: document, editing: ids, in: db) != nil else {
                throw BookmarkError.stale
            }
            guard try PageBookmark.deleteAll(db, keys: ids) == ids.count else { throw BookmarkError.stale }
        }
    }

    private static func nextPosition(in setlistID: Int64, _ db: Database) throws -> Int {
        try Int.fetchOne(
            db, sql: "SELECT COALESCE(MAX(position), -1) + 1 FROM setlistItem WHERE setlistID = ?",
            arguments: [setlistID]) ?? 0
    }
}
