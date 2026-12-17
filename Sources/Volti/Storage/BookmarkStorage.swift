import Foundation
import GRDB

/// Give each bookmark a stable score identity for metadata and setlist references.
/// Only the parent owns paper. The synthetic filename is a unique database key.
enum BookmarkStorage {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("bookmark-scores") { db in
            try db.alter(table: "score") { t in
                t.add(column: "bookmarkID", .integer).references("pageBookmark", onDelete: .cascade)
                t.add(column: "parentScoreID", .integer).references("score", onDelete: .cascade)
                t.add(column: "parentFilename", .text)
                t.add(column: "parentAddedAt", .datetime)
                t.add(column: "bookmarkStart", .integer)
                t.add(column: "bookmarkEnd", .integer)
            }
            try db.execute(sql: """
                CREATE UNIQUE INDEX score_bookmark ON score(bookmarkID) WHERE bookmarkID IS NOT NULL;
                CREATE INDEX score_parent ON score(parentScoreID) WHERE parentScoreID IS NOT NULL;
                \(createEntries())
                CREATE TRIGGER bookmark_create AFTER INSERT ON pageBookmark
                BEGIN
                    SELECT RAISE(ABORT, 'Expected physical score')
                    WHERE NOT EXISTS (SELECT 1 FROM score WHERE id = NEW.scoreID AND bookmarkID IS NULL);
                    \(createEntries(id: "NEW.id"))
                END;

                CREATE TRIGGER bookmark_parent BEFORE UPDATE OF scoreID ON pageBookmark
                WHEN NEW.scoreID IS NOT OLD.scoreID
                BEGIN SELECT RAISE(ABORT, 'Cannot move bookmark between scores'); END;

                CREATE TRIGGER bookmark_delete AFTER DELETE ON score
                WHEN OLD.bookmarkID IS NOT NULL
                BEGIN DELETE FROM pageBookmark WHERE id = OLD.bookmarkID; END;

                CREATE TRIGGER bookmark_edit AFTER UPDATE OF title, startPage, endPage ON pageBookmark
                WHEN OLD.title IS NOT NEW.title OR OLD.startPage IS NOT NEW.startPage OR OLD.endPage IS NOT NEW.endPage
                BEGIN
                    UPDATE score SET title = NEW.title, bookmarkStart = NEW.startPage, bookmarkEnd = NEW.endPage,
                        pageCount = \(updatedCount)
                    WHERE bookmarkID = NEW.id;
                END;

                CREATE TRIGGER bookmark_metadata AFTER UPDATE OF title, bookmarkStart, bookmarkEnd ON score
                WHEN NEW.bookmarkID IS NOT NULL
                BEGIN
                    UPDATE pageBookmark SET title = NEW.title, startPage = NEW.bookmarkStart, endPage = NEW.bookmarkEnd
                    WHERE id = NEW.bookmarkID AND (title IS NOT NEW.title
                        OR startPage IS NOT NEW.bookmarkStart OR endPage IS NOT NEW.bookmarkEnd);
                END;

                CREATE TRIGGER bookmark_paper AFTER UPDATE OF filename, addedAt, sha256, fileSize, modifiedAt,
                    legacyPDFLength, deletedAt, missingFilename, pageCount ON score
                WHEN NEW.bookmarkID IS NULL AND (NEW.filename IS NOT OLD.filename OR NEW.addedAt IS NOT OLD.addedAt
                    OR NEW.sha256 IS NOT OLD.sha256 OR NEW.fileSize IS NOT OLD.fileSize
                    OR NEW.modifiedAt IS NOT OLD.modifiedAt OR NEW.legacyPDFLength IS NOT OLD.legacyPDFLength
                    OR NEW.deletedAt IS NOT OLD.deletedAt OR NEW.missingFilename IS NOT OLD.missingFilename
                    OR NEW.pageCount IS NOT OLD.pageCount)
                BEGIN
                    UPDATE score SET parentFilename = NEW.filename, parentAddedAt = NEW.addedAt, sha256 = NEW.sha256,
                        fileSize = NEW.fileSize, modifiedAt = NEW.modifiedAt, legacyPDFLength = NEW.legacyPDFLength,
                        deletedAt = NEW.deletedAt, missingFilename = NEW.missingFilename, pageCount = \(updatedCount)
                    WHERE parentScoreID = NEW.id;
                END;

                CREATE TRIGGER bookmark_position AFTER UPDATE OF pageCount ON score
                WHEN NEW.bookmarkID IS NOT NULL AND NEW.pageCount > 0
                    AND (NEW.lastPage >= NEW.pageCount OR NEW.coverPage >= NEW.pageCount)
                BEGIN
                    UPDATE score SET lastPage = min(lastPage, NEW.pageCount - 1),
                        coverPage = min(coverPage, NEW.pageCount - 1),
                        lastHalf = CASE WHEN lastPage >= NEW.pageCount THEN 0 ELSE lastHalf END
                    WHERE id = NEW.id;
                END;
                """)
        }
    }

    // Keep an out-of-range bookmark and all its links while a shorter revision
    // is present. It becomes available again when its pages return.
    private static let count = """
        CASE WHEN b.startPage >= 0 AND coalesce(b.endPage, b.startPage) BETWEEN b.startPage AND p.pageCount - 1
             THEN coalesce(b.endPage, b.startPage) - b.startPage + 1 ELSE 0 END
        """
    private static let updatedCount = """
        (SELECT \(count) FROM pageBookmark b JOIN score p ON p.id = b.scoreID WHERE b.id = score.bookmarkID)
        """

    /// Backfill and new bookmarks start with the same metadata and memberships.
    /// Replace the ordinary active-library assignment with the parent's selection.
    private static func createEntries(id: String? = nil) -> String {
        let filter = id.map { "= " + $0 } ?? "IS NOT NULL"
        return """
            INSERT INTO score (filename, bookmarkID, parentScoreID, parentFilename, parentAddedAt,
                bookmarkStart, bookmarkEnd, title, addedAt, pageCount, sha256, fileSize, modifiedAt,
                legacyPDFLength, deletedAt, missingFilename, composer, genres, tags, labels,
                reference, rating, difficulty, tempo, musicalKey)
            SELECT '.Bookmarks/' || b.id, b.id, p.id, p.filename, p.addedAt,
                b.startPage, b.endPage, b.title, b.createdAt, \(count), p.sha256, p.fileSize, p.modifiedAt,
                p.legacyPDFLength, p.deletedAt, p.missingFilename, p.composer, p.genres, p.tags, p.labels,
                p.reference, p.rating, p.difficulty, p.tempo, p.musicalKey
            FROM pageBookmark b JOIN score p ON p.id = b.scoreID WHERE b.id \(filter);
            DELETE FROM library_score WHERE itemID IN (SELECT id FROM score WHERE bookmarkID \(filter));
            INSERT INTO library_score (libraryID, itemID)
            SELECT l.libraryID, s.id FROM score s JOIN library_score l ON l.itemID = s.parentScoreID
            WHERE s.bookmarkID \(filter);
            """
    }
}

extension CollectionsStore {
    /// Page and Item bookmarks share a title sequence, in the order selected.
    func cloneBookmarks(_ bookmarks: [PageBookmark], for document: AnnotationDocument, activeID: Int64?) async throws {
        guard !bookmarks.isEmpty else { return }
        try await dbQueue.write { db in
            try Self.validateBookmarkClones(bookmarks, for: document, activeID: activeID, in: db)
            var names = Set(try String.fetchAll(db, sql: "SELECT title FROM pageBookmark WHERE scoreID = ?",
                                                arguments: [document.scoreID]).map { $0.lowercased() })
            for source in bookmarks {
                let title = Self.nextBookmarkTitle(source.title, excluding: names)
                names.insert(title.lowercased())
                var metadata: Score?
                if source.isItem {
                    guard let id = source.id,
                          let item = try Score.availableEntries.filter(Column("bookmarkID") == id).fetchOne(db)
                    else { throw BookmarkError.stale }
                    metadata = item
                }
                try Self.insertCopy(into: source.scoreID, title: title, start: source.startPage,
                                    end: source.endPage, metadata: metadata, in: db)
            }
        }
    }

    static func copyRearrangedBookmarks(from sourceID: Int64, to targetID: Int64,
                                        destinations: PageDestinations, names: inout Set<String>, in db: Database) throws {
        let allowed = try restrictedBookmarkIDs(for: sourceID, in: db)
        if allowed?.isEmpty == true { return }
        var query = Score.availableEntries.filter(Column("parentScoreID") == sourceID)
        if let allowed { query = query.filter(allowed.contains(Column("bookmarkID"))) }
        let rows = try query.order(Column("bookmarkID")).fetchAll(db)
        for source in rows {
            try Task.checkCancellation()
            // Placements are appended in output order. Repeated endpoints
            // use their first occurrence and never duplicate the bookmark.
            guard let first = source.bookmarkStart, first >= 0,
                  let start = try destinations.placements(for: first).first?.page else { continue }
            var end: Int?
            if let last = source.bookmarkEnd {
                guard last >= first,
                      let mapped = try destinations.placements(for: last).first?.page,
                      mapped >= start else { continue }
                end = mapped
            }
            let title = names.contains(source.title.lowercased())
                ? nextBookmarkTitle(source.title, excluding: names) : source.title
            names.insert(title.lowercased())
            try insertCopy(into: targetID, title: title, start: start, end: end, metadata: source, in: db)
        }
    }

    private static func insertCopy(into scoreID: Int64, title: String, start: Int, end: Int?,
                                   metadata: Score?, in db: Database) throws {
        var copy = PageBookmark(id: nil, scoreID: scoreID, title: title, startPage: start, endPage: end, createdAt: Date())
        try copy.insert(db)
        guard let metadata else { return }

        // The trigger copies the parent’s defaults. A rearranged bookmark
        // retains its own values, even when a former Item is now a Page.
        guard let copyID = copy.id,
              var entry = try Score.availableEntries.filter(Column("bookmarkID") == copyID).fetchOne(db)
        else { throw BookmarkError.stale }
        try entry.updateChanges(db) {
            $0.copyMetadata(from: metadata)
            $0.title = copy.title
        }
    }

    private static func nextBookmarkTitle(_ title: String, excluding names: Set<String>) -> String {
        if let space = title.lastIndex(of: " "), space != title.startIndex {
            let tail = title[title.index(after: space)...]
            if tail.allSatisfy({ $0.isNumber }), let suffix = Int(tail), suffix > 0 {
                return numberedTitle(String(title[..<space]), after: suffix, excluding: names)
            }
        }
        return numberedTitle(title, excluding: names)
    }
}
