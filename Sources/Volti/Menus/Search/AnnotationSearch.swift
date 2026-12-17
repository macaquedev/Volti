import Foundation
import GRDB

struct AnnotationMatch: Sendable {
    let id: Int64
    let scoreID: Int64
    let page: Int
    let snippet: String
    let noteRevision: String?

    var identifier: String {
        noteRevision == nil ? "annotation-\(id)" : "note-\(scoreID)-\(page)"
    }

    static func find(_ query: String, in database: DatabaseQueue, includeNotes: Bool = false) async throws -> [Self] {
        guard !query.isEmpty else { return [] }
        return try await database.read { db in
            // Notes belong to one physical page of one PDF revision. Remind Me
            // controls presentation only, so both kinds of note are searchable.
            let notes = includeNotes ? """
                UNION ALL
                SELECT n.rowid, n.scoreID, n.page, n.text, n.sha256
                FROM scoreNote n JOIN score s ON s.id = n.scoreID AND s.sha256 = n.sha256
                WHERE s.bookmarkID IS NULL AND s.deletedAt IS NULL AND s.missingFilename IS NULL
                    AND n.page >= 0 AND n.page < s.pageCount
                """ : ""
            let rows = try Row.fetchCursor(db, sql: """
                SELECT m.id AS id, l.scoreID AS scoreID, m.page AS page, m.content, NULL AS noteRevision
                FROM annotationMark m JOIN annotationLayer l ON l.id = m.layerID
                JOIN score s ON s.id = l.scoreID
                WHERE m.kind = 'text' AND s.bookmarkID IS NULL AND s.deletedAt IS NULL
                    AND s.missingFilename IS NULL AND m.page >= 0 AND m.page < s.pageCount
                \(notes)
                ORDER BY scoreID, page, noteRevision, id
                """)
            var matches: [Self] = []
            while let row = try rows.next() {
                try Task.checkCancellation()
                let text: String = row["content"]
                guard let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                let start = text.index(range.lowerBound, offsetBy: -38, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 38, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = text[start..<end].replacingOccurrences(of: "\n", with: " ")
                matches.append(Self(id: row["id"], scoreID: row["scoreID"], page: row["page"],
                                    snippet: snippet, noteRevision: row["noteRevision"]))
            }
            return matches
        }
    }
}
