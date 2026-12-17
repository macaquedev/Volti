import Foundation
import GRDB

/// Clone and merge apply a physical offset. Rearrangement may omit a page
/// or send it to multiple rotated destinations. All page data follows this map.
struct PageDestinations: Sendable {
    private let offset: Int
    private let pageCount: Int?
    private let pages: [Int: [AnnotationPageCopy]]?

    init(offset: Int = 0, end: Int? = nil, pages: [Int: [AnnotationPageCopy]]? = nil) throws {
        guard offset >= 0, offset <= (end ?? Int.max) else { throw AnnotationStore.CommitError.invalid }
        self.offset = offset
        pageCount = end.map { $0 - offset }
        self.pages = pages
    }

    func placements(for page: Int) throws -> [AnnotationPageCopy] {
        guard page >= 0, page <= Int.max - offset else { throw AnnotationStore.CommitError.invalid }
        if let pages { return pages[page] ?? [] }
        // A shorter revision may still have edits for absent pages. Keep
        // them on the original without spilling into the next document.
        if let pageCount, page >= pageCount { return [] }
        return [AnnotationPageCopy(page: page + offset)]
    }
}

enum AnnotationRecords {
    static func copy(from sourceID: Int64, to destinationID: Int64, destinations: PageDestinations, in db: Database) throws {
        guard db.isInsideTransaction, sourceID != destinationID,
              try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM score WHERE id IN (?, ?)",
                               arguments: [sourceID, destinationID]) == 2 else {
            throw AnnotationStore.CommitError.invalid
        }
        let source = AnnotationLayer.filter(Column("scoreID") == sourceID)
        // A score layer spans all occurrences. Page layers, including the
        // special PDF layer, are independent for every destination page.
        var layerIDs: [Int64: [Int?: Int64]] = [:]
        func target(_ original: Int64, _ page: Int) throws -> Int64 {
            guard let ids = layerIDs[original], let id = ids[page] ?? ids[nil] else {
                throw AnnotationStore.CommitError.invalid
            }
            return id
        }
        // Preserve ID tie-breaks in render order. Imported pixels become
        // independent edits, outside future replacements of the source.
        for layer in try source.order(Column("id")).fetchAll(db) {
            try Task.checkCancellation()
            guard let originalID = layer.id else { throw AnnotationStore.CommitError.invalid }
            let targets: [Int?] = try layer.page.map { try destinations.placements(for: $0).map(\.page) } ?? [nil]
            guard !targets.isEmpty else { continue }
            for page in targets {
                var copy = layer
                copy.id = nil
                copy.scoreID = destinationID
                copy.page = page
                try copy.insert(db)
                guard let id = copy.id else { throw AnnotationStore.CommitError.invalid }
                layerIDs[originalID, default: [:]][page] = id
            }

            // Unrotated blobs stay in SQLite, including large imported images.
            let blobs: [any TableRecord.Type] = [AnnotationDrawingRecord.self, AnnotationImageRecord.self]
            for table in blobs {
                let contentPages = try Int.fetchAll(db.makeStatement(literal: "SELECT page FROM \(table) WHERE layerID = \(originalID)"))
                for page in contentPages {
                    guard layer.applies(to: page) else { throw AnnotationStore.CommitError.invalid }
                    for placement in try destinations.placements(for: page) {
                        let id = try target(originalID, placement.page)
                        if placement.turn == nil {
                            try db.execute(literal: """
                                INSERT INTO \(table) (layerID, page, data)
                                SELECT \(id), \(placement.page), data FROM \(table) WHERE layerID = \(originalID) AND page = \(page)
                                """)
                        } else {
                            try Task.checkCancellation()
                            guard let data = try Data.fetchOne(db.makeStatement(literal: """
                                SELECT data FROM \(table) WHERE layerID = \(originalID) AND page = \(page)
                                """)) else { throw AnnotationStore.CommitError.invalid }
                            let rotated = try placement.rotated(data, drawing: table == AnnotationDrawingRecord.self)
                            try db.execute(literal: """
                                INSERT INTO \(table) (layerID, page, data) VALUES (\(id), \(placement.page), \(rotated))
                                """)
                        }
                    }
                }
            }
        }

        let marks = AnnotationMark.filter(source.select(Column("id")).contains(Column("layerID")))
        for mark in try marks.order(Column("id")).fetchAll(db) {
            for placement in try destinations.placements(for: mark.page) {
                var copy = mark
                copy.id = nil
                copy.layerID = try target(mark.layerID, placement.page)
                placement.place(&copy)
                try copy.insert(db)
            }
        }
    }
}
