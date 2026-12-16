import GRDB

enum AnnotationRecords {
    /// Append one source score's annotations in the caller's write transaction.
    /// Offsets count physical PDF pages. A merge calls this once per source in selection order.
    static func copy(from sourceID: Int64, to destinationID: Int64, pageOffset: Int, in db: Database) throws {
        guard db.isInsideTransaction, sourceID != destinationID, pageOffset >= 0,
              try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM score WHERE id IN (?, ?)",
                               arguments: [sourceID, destinationID]) == 2 else {
            throw AnnotationStore.CommitError.invalid
        }

        let source = AnnotationLayer.filter(Column("scoreID") == sourceID)
        let pages = 0...(Int.max - pageOffset)
        var layerIDs: [Int64: Int64] = [:]
        // Preserve ID tie-breaks in render order. Do not copy forScoreImportedLayer:
        // imported pixels become independent edits, outside future import replacements.
        for var layer in try source.order(Column("id")).fetchAll(db) {
            guard let originalID = layer.id else { throw AnnotationStore.CommitError.invalid }
            let pdfPage = layer.isPDFLayer ? layer.page : nil
            if let page = layer.page {
                guard pages.contains(page) else { throw AnnotationStore.CommitError.invalid }
                layer.page = page + pageOffset
            }
            layer.id = nil
            layer.scoreID = destinationID
            try layer.insert(db)
            guard let newID = layer.id else { throw AnnotationStore.CommitError.invalid }
            layerIDs[originalID] = newID

            // Validate PDF scope before moving any content. Only page numbers cross
            // into Swift here, even for a score layer spanning many large images.
            let contentPages = try Int.fetchAll(db, sql: """
                SELECT page FROM annotationDrawing WHERE layerID = ?
                UNION ALL SELECT page FROM annotationImage WHERE layerID = ?
                UNION ALL SELECT page FROM annotationMark WHERE layerID = ?
                """, arguments: [originalID, originalID, originalID])
            guard contentPages.allSatisfy({ pages.contains($0) && (pdfPage == nil || pdfPage == $0) }) else {
                throw AnnotationStore.CommitError.invalid
            }
            let blobs: [any TableRecord.Type] = [AnnotationDrawingRecord.self, AnnotationImageRecord.self]
            for table in blobs {
                try db.execute(literal: """
                    INSERT INTO \(table) (layerID, page, data)
                    SELECT \(newID), page + \(pageOffset), data FROM \(table) WHERE layerID = \(originalID)
                    """)
            }
        }

        // Copy complete typed marks in original paint order, including text box and stamp properties.
        let marks = AnnotationMark.filter(source.select(Column("id")).contains(Column("layerID")))
        for var mark in try marks.order(Column("id")).fetchAll(db) {
            guard let newID = layerIDs[mark.layerID] else { throw AnnotationStore.CommitError.invalid }
            mark.id = nil
            mark.layerID = newID
            mark.page += pageOffset
            try mark.insert(db)
        }
    }
}
