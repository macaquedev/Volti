import Foundation
import GRDB

/// Private plain text on a physical page. Keep older PDF revisions separate
/// so replacing a file cannot attach its reminders to different music.
struct ScoreNote: Equatable, Sendable, Decodable, FetchableRecord {
    var text = ""
    var remind = false

    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("score-page-notes") { db in
            try db.create(table: "scoreNote") { t in
                t.column("scoreID", .integer).notNull().references("score", onDelete: .cascade)
                t.column("sha256", .text).notNull()
                t.column("page", .integer).notNull()
                t.column("text", .text).notNull()
                t.column("remind", .boolean).notNull()
                t.primaryKey(["scoreID", "sha256", "page"])
            }
        }
    }

    /// Older Item editors saved absolute page numbers under virtual score IDs.
    /// Keep historical PDF revisions intact. Never choose between conflicting notes.
    static func registerBookmarkRecovery(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("physical-page-notes") { db in
            try db.execute(sql: """
                CREATE TABLE scoreNoteRecovery (
                    scoreID INTEGER NOT NULL REFERENCES score(id) ON DELETE CASCADE,
                    sha256 TEXT NOT NULL, page INTEGER NOT NULL,
                    sourceScoreID INTEGER NOT NULL, bookmarkID INTEGER NOT NULL, title TEXT NOT NULL,
                    startPage INTEGER, endPage INTEGER, createdAt DATETIME NOT NULL,
                    text TEXT NOT NULL, remind BOOLEAN NOT NULL,
                    PRIMARY KEY (scoreID, sha256, page, sourceScoreID)
                );

                INSERT INTO scoreNote (scoreID, sha256, page, text, remind)
                SELECT s.parentScoreID, n.sha256, n.page, MIN(n.text), MIN(n.remind)
                FROM scoreNote n JOIN score s ON s.id = n.scoreID
                WHERE s.bookmarkID IS NOT NULL AND s.parentScoreID IS NOT NULL
                GROUP BY s.parentScoreID, n.sha256, n.page
                HAVING MIN(n.text) = MAX(n.text) AND MIN(n.remind) = MAX(n.remind)
                ON CONFLICT(scoreID, sha256, page) DO NOTHING;

                -- Only the parent owns these variants. Removing an Item must leave them recoverable.
                INSERT INTO scoreNoteRecovery
                    (scoreID, sha256, page, sourceScoreID, bookmarkID, title, startPage, endPage, createdAt, text, remind)
                SELECT s.parentScoreID, n.sha256, n.page, s.id, s.bookmarkID, s.title, s.bookmarkStart,
                       s.bookmarkEnd, s.addedAt, n.text, n.remind
                FROM scoreNote n JOIN score s ON s.id = n.scoreID
                LEFT JOIN scoreNote p ON p.scoreID = s.parentScoreID AND p.sha256 = n.sha256 AND p.page = n.page
                WHERE s.bookmarkID IS NOT NULL AND s.parentScoreID IS NOT NULL
                    AND (p.scoreID IS NULL OR p.text <> n.text OR p.remind <> n.remind);

                DELETE FROM scoreNote WHERE scoreID IN (
                    SELECT id FROM score WHERE bookmarkID IS NOT NULL AND parentScoreID IS NOT NULL
                );
                """)
        }
    }

    fileprivate static func read(for score: Score, page: Int, in db: Database) throws
        -> (document: AnnotationDocument, note: Self) {
        guard let id = score.documentID else { throw ReaderStorage.Conflict.score }
        let document = AnnotationDocument(scoreID: id, sha256: score.sha256, addedAt: score.documentAddedAt)
        let pages: Range<Int>
        if score.isBookmark {
            // A valid parent page alone doesn't prove that the Item still covers it.
            do { pages = try score.currentDocument(in: db).documentRange }
            catch CocoaError.fileReadUnknown { throw ReaderStorage.Conflict.score }
        } else {
            pages = try ReaderStorage.pages(in: db, scoreID: id, sha256: document.sha256, addedAt: document.addedAt)
        }
        guard pages.contains(page) else { throw ReaderStorage.Conflict.score }
        let note = try Self.fetchOne(db, sql: """
            SELECT text, remind FROM scoreNote WHERE scoreID = ? AND sha256 = ? AND page = ?
            """, arguments: [id, score.sha256, page]) ?? Self()
        return (document, note)
    }

    static func copy(from source: Score, to target: Score, destinations: PageDestinations, in db: Database) throws {
        let pages = try Int.fetchAll(db, sql: "SELECT page FROM scoreNote WHERE scoreID = ? AND sha256 = ?",
                                     arguments: [source.id, source.sha256])
        for page in pages {
            try Task.checkCancellation()
            for copy in try destinations.placements(for: page) {
                guard (0..<target.pageCount).contains(copy.page) else { throw ReaderStorage.Conflict.score }
                try db.execute(sql: """
                    INSERT INTO scoreNote (scoreID, sha256, page, text, remind)
                    SELECT ?, ?, ?, text, remind FROM scoreNote WHERE scoreID = ? AND sha256 = ? AND page = ?
                    """, arguments: [target.id, target.sha256, copy.page, source.id, source.sha256, page])
            }
        }
    }
}

extension ScoreStore {
    nonisolated func loadNote(for score: Score, page: Int) throws -> ScoreNote {
        try dbQueue.read { try ScoreNote.read(for: score, page: page, in: $0).note }
    }

    @discardableResult
    nonisolated func saveNote(_ note: ScoreNote, for score: Score, page: Int, replacing old: ScoreNote) throws -> AnnotationDocument {
        try dbQueue.write { db in
            let (document, current) = try ScoreNote.read(for: score, page: page, in: db)
            guard current == old else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "This note has changed. Reopen Notes to see the saved version."
                ])
            }
            if note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try db.execute(sql: "DELETE FROM scoreNote WHERE scoreID = ? AND sha256 = ? AND page = ?",
                               arguments: [document.scoreID, document.sha256, page])
            } else if note != old {
                try db.execute(sql: """
                    INSERT INTO scoreNote (scoreID, sha256, page, text, remind) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(scoreID, sha256, page) DO UPDATE SET text = excluded.text, remind = excluded.remind
                    """, arguments: [document.scoreID, document.sha256, page, note.text, note.remind])
            }
            return document
        }
    }
}
