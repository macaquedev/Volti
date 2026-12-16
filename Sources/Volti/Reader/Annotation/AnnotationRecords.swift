import Foundation
import GRDB

/// Annotation geometry is stored in page space: the page is `width` units wide, whatever its rendered size.
enum AnnotationSpace {
    static let width: CGFloat = 1000
}

struct AnnotationLayer: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "annotationLayer"

    var id: Int64?
    var scoreID: Int64
    /// `nil` for a score layer, shared by every page.
    var page: Int?
    var name: String
    var position: Int
    var isVisible: Bool
    var createdAt: Date

    var isScoreLayer: Bool { page == nil }

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct AnnotationDrawingRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "annotationDrawing"

    var layerID: Int64
    var page: Int
    var data: Data
}

/// A raster layer page, such as one imported from forScore: a transparent PNG that spans exactly
/// the page's rect (page space `AnnotationSpace.width` wide, aspect from the PDF page's crop box).
struct AnnotationImageRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "annotationImage"

    var layerID: Int64
    var page: Int
    var data: Data
}

/// forScore's text fonts: a family and one of its named styles.
enum TextFont {
    static let defaultFamily = "Helvetica"
    static let defaultStyle = "Regular"

}

struct AnnotationMark: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "annotationMark"

    enum Kind: String, Codable { case text, stamp }

    var id: Int64?
    var layerID: Int64
    var page: Int
    var kind: Kind
    var content: String
    var x: Double
    var y: Double
    var size: Double
    var colour: String
    var fontFamily: String = TextFont.defaultFamily
    var fontStyle: String = TextFont.defaultStyle
    /// Stamps only. nil is a stamp made before tint could be switched off: glyphs tinted, images plain.
    var tinted: Bool?

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct DrawingKey: Hashable, Sendable {
    let layerID: Int64
    let page: Int
}

struct AnnotationSnapshot: Sendable {
    var layers: [AnnotationLayer] = []
    var drawings: [DrawingKey: Data] = [:]
    var images: [DrawingKey: Data] = [:]
    var marks: [AnnotationMark] = []
}

struct AnnotationStore: Sendable {
    let dbQueue: DatabaseQueue

    func load(scoreID: Int64) async throws -> AnnotationSnapshot {
        try await dbQueue.read { db in
            let layers = try AnnotationLayer
                .filter(Column("scoreID") == scoreID)
                .order(Column("position"), Column("id"))
                .fetchAll(db)
            let ids = layers.compactMap(\.id)
            let drawings = try AnnotationDrawingRecord.filter(ids.contains(Column("layerID"))).fetchAll(db)
            let images = try AnnotationImageRecord.filter(ids.contains(Column("layerID"))).fetchAll(db)
            let marks = try AnnotationMark.filter(ids.contains(Column("layerID"))).fetchAll(db)
            var drawingMap: [DrawingKey: Data] = [:]
            for drawing in drawings { drawingMap[DrawingKey(layerID: drawing.layerID, page: drawing.page)] = drawing.data }
            var imageMap: [DrawingKey: Data] = [:]
            for image in images { imageMap[DrawingKey(layerID: image.layerID, page: image.page)] = image.data }
            return AnnotationSnapshot(layers: layers, drawings: drawingMap, images: imageMap, marks: marks)
        }
    }

    func insert(_ layer: AnnotationLayer) throws -> AnnotationLayer {
        try dbQueue.write { db in
            var layer = layer
            try layer.insert(db)
            return layer
        }
    }

    func update(_ layers: [AnnotationLayer]) throws {
        try dbQueue.write { db in for layer in layers { try layer.update(db) } }
    }

    func deleteLayer(id: Int64) throws {
        _ = try dbQueue.write { db in try AnnotationLayer.deleteOne(db, key: id) }
    }

    func saveDrawing(_ data: Data?, key: DrawingKey) throws {
        try dbQueue.write { db in
            if let data {
                try AnnotationDrawingRecord(layerID: key.layerID, page: key.page, data: data).save(db)
            } else {
                try db.execute(
                    sql: "DELETE FROM annotationDrawing WHERE layerID = ? AND page = ?",
                    arguments: [key.layerID, key.page])
            }
        }
    }

    func moveDrawing(from source: DrawingKey, to target: DrawingKey) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE annotationDrawing SET layerID = ?, page = ? WHERE layerID = ? AND page = ?",
                arguments: [target.layerID, target.page, source.layerID, source.page])
        }
    }

    func saveImage(_ data: Data?, key: DrawingKey) throws {
        try dbQueue.write { db in
            if let data {
                try AnnotationImageRecord(layerID: key.layerID, page: key.page, data: data).save(db)
            } else {
                try db.execute(
                    sql: "DELETE FROM annotationImage WHERE layerID = ? AND page = ?",
                    arguments: [key.layerID, key.page])
            }
        }
    }

    func moveImage(from source: DrawingKey, to target: DrawingKey) throws {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE annotationImage SET layerID = ?, page = ? WHERE layerID = ? AND page = ?",
                arguments: [target.layerID, target.page, source.layerID, source.page])
        }
    }

    func insert(_ mark: AnnotationMark) throws -> AnnotationMark {
        try dbQueue.write { db in
            var mark = mark
            try mark.insert(db)
            return mark
        }
    }

    func update(_ mark: AnnotationMark) throws {
        try dbQueue.write { db in try mark.update(db) }
    }

    func deleteMark(id: Int64) throws {
        _ = try dbQueue.write { db in try AnnotationMark.deleteOne(db, key: id) }
    }

    func replaceMarks(on page: Int, layerIDs: [Int64], with marks: [AnnotationMark]) throws -> [AnnotationMark] {
        try dbQueue.write { db in
            try AnnotationMark
                .filter(layerIDs.contains(Column("layerID")) && Column("page") == page)
                .deleteAll(db)
            return try marks.map { mark in
                var copy = mark
                copy.id = nil
                try copy.insert(db)
                return copy
            }
        }
    }

    /// Replace a single page atomically. Pasted marks arrive without IDs. Restored
    /// marks keep theirs so earlier undo actions continue to address the same marks.
    func writeLayerPage(_ key: DrawingKey, drawing: Data?, image: Data?, marks: [AnnotationMark]) throws -> [AnnotationMark] {
        try dbQueue.write { db in
            try AnnotationDrawingRecord.filter(Column("layerID") == key.layerID && Column("page") == key.page).deleteAll(db)
            try AnnotationImageRecord.filter(Column("layerID") == key.layerID && Column("page") == key.page).deleteAll(db)
            try AnnotationMark.filter(Column("layerID") == key.layerID && Column("page") == key.page).deleteAll(db)
            if let drawing { try AnnotationDrawingRecord(layerID: key.layerID, page: key.page, data: drawing).insert(db) }
            if let image { try AnnotationImageRecord(layerID: key.layerID, page: key.page, data: image).insert(db) }
            return try marks.map { mark in
                var updated = mark
                updated.layerID = key.layerID
                updated.page = key.page
                try updated.insert(db)
                return updated
            }
        }
    }

    func deleteAll(scoreID: Int64) throws {
        _ = try dbQueue.write { db in try AnnotationLayer.filter(Column("scoreID") == scoreID).deleteAll(db) }
    }
}
