import Foundation
import GRDB

struct AnnotationMatch: Sendable {
    let id: Int64
    let scoreID: Int64
    let page: Int
    let snippet: String

    static func find(_ query: String, in database: DatabaseQueue) async throws -> [Self] {
        guard !query.isEmpty else { return [] }
        return try await database.read { db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT m.id, l.scoreID, m.page, m.content
                FROM annotationMark m JOIN annotationLayer l ON l.id = m.layerID
                WHERE m.kind = 'text'
                ORDER BY l.scoreID, m.page, m.id
                """)
            var matches: [Self] = []
            while let row = try rows.next() {
                try Task.checkCancellation()
                let text: String = row["content"]
                guard let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                let start = text.index(range.lowerBound, offsetBy: -38, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: 38, limitedBy: text.endIndex) ?? text.endIndex
                let snippet = text[start..<end].replacingOccurrences(of: "\n", with: " ")
                matches.append(Self(id: row["id"], scoreID: row["scoreID"], page: row["page"], snippet: snippet))
            }
            return matches
        }
    }
}
