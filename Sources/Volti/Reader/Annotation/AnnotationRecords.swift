import Foundation
import GRDB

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
    var isPDFLayer: Bool = false

    var isScoreLayer: Bool { page == nil }

    /// Hidden layers still participate in Clear All, copies and editable exports.
    func applies(to physicalPage: Int) -> Bool { isScoreLayer || page == physicalPage }

    /// Paint edits to the PDF first, beneath all ordinary score and page layers.
    private var renderKey: (Int, Int, Int64) {
        (isPDFLayer ? 0 : isScoreLayer ? 1 : 2, position, id ?? 0)
    }

    static func renderOrder(_ lhs: Self, _ rhs: Self) -> Bool { lhs.renderKey < rhs.renderKey }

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
    /// New text boxes use a top-left origin and width in page units.
    /// Imported and legacy text with no width stays centered at (x, y).
    var textWidth: Double? = nil
    var orientation: MarkOrientation? = nil

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct DrawingKey: Codable, Hashable, Sendable {
    let layerID: Int64
    let page: Int
}

struct AnnotationSnapshot: Codable, Equatable, Sendable {
    var layers: [AnnotationLayer] = []
    var drawings: [DrawingKey: Data] = [:]
    var images: [DrawingKey: Data] = [:]
    var marks: [AnnotationMark] = []
}

private protocol AnnotationRow: MutablePersistableRecord, Equatable {
    var id: Int64? { get set }
}

extension AnnotationLayer: AnnotationRow {}
extension AnnotationMark: AnnotationRow {}

/// Pins edits to the PDF opened by the renderer. A rename is harmless, a
/// replacement at the same row ID or a same-hash clone is a different score.
struct AnnotationDocument: Codable, Equatable, Sendable {
    let scoreID: Int64
    let sha256: String
    let addedAt: Date

    init(scoreID: Int64, sha256: String, addedAt: Date) {
        self.scoreID = scoreID
        self.sha256 = sha256
        // Fresh imports may still have sub-millisecond precision in memory.
        self.addedAt = Date.fromDatabaseValue(addedAt.databaseValue) ?? addedAt
    }

    fileprivate func pages(in db: Database, range: Range<Int>? = nil) throws -> Range<Int> {
        try ReaderStorage.pages(in: db, scoreID: scoreID, sha256: sha256, addedAt: addedAt, documentRange: range)
    }
}

struct AnnotationStore: Sendable {
    let dbQueue: DatabaseQueue

    enum CommitError: LocalizedError {
        case stale, invalid

        var errorDescription: String? {
            switch self {
            case .stale: "The annotations for this score have changed since you opened them."
            case .invalid: "These annotations contain invalid layer or mark references."
            }
        }
    }

    func load(_ document: AnnotationDocument) async throws -> AnnotationSnapshot {
        try await dbQueue.read { try Self.checkedSnapshot($0, document) }
    }

    func loadCurrent(_ document: AnnotationDocument) throws -> AnnotationSnapshot {
        try dbQueue.read { try Self.checkedSnapshot($0, document) }
    }

    private static func checkedSnapshot(_ db: Database, _ document: AnnotationDocument) throws -> AnnotationSnapshot {
        _ = try document.pages(in: db)
        return try snapshot(db, scoreID: document.scoreID)
    }

    func load(scoreID: Int64, visiblePage: Int? = nil) async throws -> AnnotationSnapshot {
        try await dbQueue.read { try Self.snapshot($0, scoreID: scoreID, visiblePage: visiblePage) }
    }

    func loadCurrent(scoreID: Int64, visiblePage: Int? = nil) throws -> AnnotationSnapshot {
        try dbQueue.read { try Self.snapshot($0, scoreID: scoreID, visiblePage: visiblePage) }
    }

    /// Previews need only visible layers on one physical page. Filter the child
    /// queries too, since a score-wide layer can hold images for every page.
    private static func snapshot(_ db: Database, scoreID: Int64, visiblePage: Int? = nil) throws -> AnnotationSnapshot {
        var request = AnnotationLayer.filter(Column("scoreID") == scoreID)
        if let visiblePage {
            request = request.filter(Column("isVisible") == true && (Column("page") == nil || Column("page") == visiblePage))
        }
        let layers = try request.fetchAll(db).sorted(by: AnnotationLayer.renderOrder)
        guard !layers.isEmpty else { return AnnotationSnapshot() }
        var belongsToScore = layers.compactMap(\.id).contains(Column("layerID"))
        if let visiblePage { belongsToScore = belongsToScore && Column("page") == visiblePage }
        let drawings = try AnnotationDrawingRecord.filter(belongsToScore).fetchAll(db)
        let images = try AnnotationImageRecord.filter(belongsToScore).fetchAll(db)
        let marks = try AnnotationMark.filter(belongsToScore).order(Column("id")).fetchAll(db)
        return AnnotationSnapshot(
            layers: layers,
            drawings: Dictionary(uniqueKeysWithValues: drawings.map { (DrawingKey(layerID: $0.layerID, page: $0.page), $0.data) }),
            images: Dictionary(uniqueKeysWithValues: images.map { (DrawingKey(layerID: $0.layerID, page: $0.page), $0.data) }),
            marks: marks)
    }

    /// Read after rollback, never from the middle of a failed batch.
    func currentPages(_ document: AnnotationDocument) throws -> ReaderStorage.Pages {
        try dbQueue.read { db in
            _ = try document.pages(in: db)
            return try ReaderStorage.Pages(db, scoreID: document.scoreID)
        }
    }

    /// A journal may outlive its Item scope or the original button/link rows.
    /// Check every marker before resuming. Commit repeats this under the write lock.
    func canResume(_ markers: ReaderStorage.MarkerDraft, for document: AnnotationDocument,
                   page: Int, in range: Range<Int>?, allowDeletion: Bool) throws -> Bool {
        guard let range, range.contains(page) else { return false }
        do {
            return try dbQueue.read { db in
                let pages = try document.pages(in: db, range: range)
                for (marker, edit) in markers.changes {
                    guard marker.sourcePage == page, allowDeletion || edit != .erase else { return false }
                    try marker.requireCurrent(in: db, owner: document.scoreID, pages: pages)
                }
                return true
            }
        } catch is ReaderStorage.Conflict {
            return false
        }
    }

    /// Compare and apply the whole session under the same write lock. Positive IDs
    /// must belong to this score. Negative IDs exist only in the editing session.
    func commit(_ document: AnnotationDocument, replacing baseline: AnnotationSnapshot, with edited: AnnotationSnapshot,
                markers: ReaderStorage.MarkerDraft = .init(), documentRange: Range<Int>? = nil)
        throws -> (snapshot: AnnotationSnapshot, layerIDs: [Int64: Int64], pages: ReaderStorage.Pages?)
    {
        try dbQueue.write { db in
            let scoreID = document.scoreID
            guard markers.isEmpty || documentRange != nil else { throw ReaderStorage.Conflict.score }
            let range = try document.pages(in: db, range: documentRange)
            let current = try Self.snapshot(db, scoreID: scoreID)
            guard current == baseline else { throw CommitError.stale }
            for (marker, edit) in markers.changes {
                try marker.apply(edit, in: db, owner: scoreID, pages: range)
            }
            let pages = markers.isEmpty ? nil : try ReaderStorage.Pages(db, scoreID: scoreID)
            guard current != edited else { return (current, [:], pages) }

            guard edited.layers.allSatisfy({ $0.scoreID == scoreID }) else { throw CommitError.invalid }
            let layers = try Self.persist(db, current.layers, edited.layers)
            let layerIDs = Set(edited.layers.compactMap(\.id))
            let pdfPages = Dictionary(uniqueKeysWithValues: edited.layers.compactMap { layer -> (Int64, Int)? in
                guard layer.isPDFLayer, let id = layer.id, let page = layer.page else { return nil }
                return (id, page)
            })
            func resolve(_ id: Int64, _ page: Int) throws -> Int64 {
                guard layerIDs.contains(id), pdfPages[id] == nil || pdfPages[id] == page else { throw CommitError.invalid }
                return layers.inserted[id] ?? id
            }

            try Self.syncPages(db, current.drawings, edited.drawings, resolve, AnnotationDrawingRecord.init(layerID:page:data:))
            try Self.syncPages(db, current.images, edited.images, resolve, AnnotationImageRecord.init(layerID:page:data:))
            let marks = try Self.persist(db, current.marks, edited.marks.map { mark in
                var copy = mark
                copy.layerID = try resolve(mark.layerID, mark.page)
                return copy
            })

            // Move surviving marks before cascading deletion of their old layers.
            try AnnotationMark.deleteAll(db, keys: marks.deleted)
            try AnnotationLayer.deleteAll(db, keys: layers.deleted)
            return (try Self.snapshot(db, scoreID: scoreID), layers.inserted, pages)
        }
    }

    /// Only update rows fetched for this score. Replacing a layer would cascade
    /// to its children and erase its forScore import mapping.
    private static func persist<Row: AnnotationRow>(_ db: Database, _ current: [Row], _ edited: [Row])
        throws -> (inserted: [Int64: Int64], deleted: [Int64])
    {
        var remaining = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var inserted: [Int64: Int64] = [:]
        for var row in edited {
            guard let id = row.id else { throw CommitError.invalid }
            if id < 0 {
                guard inserted[id] == nil else { throw CommitError.invalid }
                row.id = nil
                try row.insert(db)
                guard let assigned = row.id else { throw CommitError.invalid }
                inserted[id] = assigned
            } else {
                guard id > 0, let old = remaining.removeValue(forKey: id) else { throw CommitError.invalid }
                if old != row { try row.update(db) }
            }
        }
        return (inserted, remaining.keys.compactMap { $0 })
    }

    private static func syncPages<Record: PersistableRecord>(
        _ db: Database, _ current: [DrawingKey: Data], _ edited: [DrawingKey: Data],
        _ resolve: (Int64, Int) throws -> Int64, _ record: (Int64, Int, Data) -> Record
    ) throws {
        for key in current.keys where edited[key] == nil {
            try Record.deleteOne(db, key: ["layerID": key.layerID, "page": key.page])
        }
        for (key, data) in edited {
            let id = try resolve(key.layerID, key.page)
            if current[key] != data { try record(id, key.page, data).save(db) }
        }
    }
}
