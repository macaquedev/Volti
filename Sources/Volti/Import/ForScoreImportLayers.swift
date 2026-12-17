import Foundation
import GRDB

/// An import replaces the previously imported layers of one score as a unit.
/// Decode every page before the database transaction can remove any rows.
struct ForScoreImportLayers: Sendable {
    struct Layer: Sendable {
        let page: Int
        let name: String
        let isVisible: Bool
        var forScoreID: String?
        var png: Data?
        var marks: [AnnotationMark] = []
    }

    var layers: [Layer] = []

    static func prepare(
        pdf: @autoclosure () throws -> Data, drawings: [ForScoreBackup.PageDrawing],
        texts: [Int: [ForScoreTextAnnotation]], read: (ForScoreBackup.PageDrawing) throws -> [ForScoreLayer]
    ) throws -> Self {
        guard !drawings.isEmpty || !texts.isEmpty else { return Self() }
        let document = try ForScoreImportDocument(data: pdf())
        return try prepare(drawings: drawings, texts: texts, pageSize: document.pageSize,
                           read: read, crop: ForScoreImportDocument.cropToPage(_:canvas:))
    }

    static func prepare(
        drawings: [ForScoreBackup.PageDrawing], texts: [Int: [ForScoreTextAnnotation]],
        pageSize: (Int) throws -> CGSize, read: (ForScoreBackup.PageDrawing) throws -> [ForScoreLayer],
        crop: (Data, ForScoreCanvas) throws -> Data?
    ) throws -> Self {
        let byPage = Dictionary(drawings.map { ($0.page, $0) }, uniquingKeysWith: { first, _ in first })
        var batch = Self()
        for number in Set(byPage.keys).union(texts.keys).sorted() {
            try Task.checkCancellation()
            guard number > 0 else { throw PlistError(message: "Invalid annotation page.") }
            let page = number - 1
            let size = try pageSize(page)
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else {
                throw PlistError(message: "Invalid PDF page size.")
            }
            let canvas = ForScoreCanvas(page: size)
            var layers: [Layer] = []
            if let drawing = byPage[number] {
                for layer in try read(drawing) {
                    layers.append(Layer(page: page, name: layer.name, isVisible: layer.isVisible,
                                        forScoreID: layer.layerID, png: try layer.png.flatMap { try crop($0, canvas) }))
                }
            }
            for annotation in texts[number] ?? [] {
                let placement = canvas.placement(of: annotation)
                let mark = AnnotationMark(
                    layerID: 0, page: page, kind: .text, content: annotation.text,
                    x: placement.x, y: placement.y, size: placement.size,
                    colour: ForScoreCanvas.hex(forColourNamed: annotation.colourName))
                let target = layers.firstIndex { $0.forScoreID != nil && $0.forScoreID == annotation.layerID }
                    ?? layers.firstIndex { $0.forScoreID == nil && $0.name == ForScoreBackup.layerArchiveName }
                if let target {
                    layers[target].marks.append(mark)
                } else {
                    layers.append(Layer(page: page, name: ForScoreBackup.layerArchiveName, isVisible: true, marks: [mark]))
                }
            }
            batch.layers += layers.filter { $0.png != nil || !$0.marks.isEmpty }
        }
        return batch
    }

    /// IDs and timestamps are assigned by the local database. Compare only
    /// content and paint order. Keep image bytes out of the JSON digest input.
    private struct Signature: Encodable {
        let page: Int
        let position: Int
        let name: String
        let isVisible: Bool
        let image: String?
        let marks: [AnnotationMark]

        init(_ layer: Layer, position: Int) {
            page = layer.page
            self.position = position
            name = layer.name
            isVisible = layer.isVisible
            image = layer.png.map(FileHash.sha256(of:))
            marks = layer.marks.map { mark in
                var copy = mark
                copy.id = nil
                copy.layerID = 0
                return copy
            }
        }

        static func digest(_ layers: [Signature]) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try FileHash.sha256(of: encoder.encode(layers))
        }
    }

    private static func current(_ scoreID: Int64, in db: Database) throws -> [Signature] {
        let imported = try AnnotationLayer.fetchAll(db, sql: """
            SELECT l.* FROM annotationLayer l JOIN forScoreImportedLayer f ON l.id = f.layerID
            WHERE l.scoreID = ? ORDER BY l.page, l.position, l.id
            """, arguments: [scoreID])
        return try imported.map { layer in
            guard let id = layer.id, let page = layer.page, !layer.isPDFLayer,
                  try AnnotationDrawingRecord.filter(Column("layerID") == id).fetchCount(db) == 0 else {
                throw conflict
            }
            let images = try AnnotationImageRecord.filter(Column("layerID") == id).fetchAll(db)
            guard images.allSatisfy({ $0.page == page }) else { throw conflict }
            let marks = try AnnotationMark.filter(Column("layerID") == id).order(Column("id")).fetchAll(db)
            return Signature(Layer(page: page, name: layer.name, isVisible: layer.isVisible,
                                   png: images.first?.data, marks: marks), position: layer.position)
        }
    }

    private static let conflict = PlistError(message: "Existing layers may contain local edits. Kept this score unchanged.")

    func replace(scoreID: Int64, in db: Database) throws {
        guard !layers.isEmpty else { return } // Metadata-only imports have no replacement to offer.
        guard db.isInsideTransaction else { throw AnnotationStore.CommitError.invalid }
        var positions: [Int: Int] = [:]
        let incoming = layers.map { layer in
            defer { positions[layer.page, default: 0] += 1 }
            return Signature(layer, position: positions[layer.page, default: 0])
        }
        let next = try Signature.digest(incoming)
        let existing = try Self.current(scoreID, in: db)
        let current = try Signature.digest(existing)
        let previous = try String.fetchOne(db, sql: "SELECT digest FROM forScoreImportBaseline WHERE scoreID = ?", arguments: [scoreID])
        // An exact reimport can safely establish a baseline for older libraries.
        // A different archive cannot prove that their old layers are pristine.
        if current != next {
            guard previous == current || (previous == nil && existing.isEmpty) else { throw Self.conflict }
            try db.execute(sql: """
                DELETE FROM annotationLayer WHERE scoreID = ? AND id IN (SELECT layerID FROM forScoreImportedLayer)
                """, arguments: [scoreID])
            for (source, signature) in zip(layers, incoming) {
                var layer = AnnotationLayer(scoreID: scoreID, page: source.page, name: source.name,
                                            position: signature.position, isVisible: source.isVisible, createdAt: Date())
                try layer.insert(db)
                guard let id = layer.id else { throw AnnotationStore.CommitError.invalid }
                try db.execute(sql: "INSERT INTO forScoreImportedLayer (layerID) VALUES (?)", arguments: [id])
                if let png = source.png {
                    try AnnotationImageRecord(layerID: id, page: source.page, data: png).insert(db)
                }
                for var mark in signature.marks {
                    mark.layerID = id
                    try mark.insert(db)
                }
            }
        }
        if previous != next {
            try db.execute(sql: "INSERT OR REPLACE INTO forScoreImportBaseline (scoreID, digest) VALUES (?, ?)",
                           arguments: [scoreID, next])
        }
    }
}
