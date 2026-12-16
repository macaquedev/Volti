import Foundation
import GRDB
import ImageIO
@preconcurrency import PDFKit
import UniformTypeIdentifiers

struct ForScoreImportSummary: Codable, Sendable {
    var scoresInBackup = 0
    var scoresMatched = 0
    var missingScores: [String] = []
    var layers = 0
    var textMarks = 0
    var setlistsCreated = 0
    var setlistsAlreadyPresent: [String] = []
    var setlistItemsSkipped: [String] = []
    var unmappedFields: [String: Int] = [:]
    var skipped: [String] = []
    var warnings: [String] = []

    var unmappedFieldLines: [String] {
        unmappedFields.sorted { $0.key < $1.key }.map { "unmapped field \($0.key) (\($0.value) \($0.value == 1 ? "score" : "scores"))" }
    }

    var text: String {
        var lines = [
            "Scores: \(scoresMatched) matched, \(missingScores.count) not in library",
            "Annotation layers: \(layers)",
            "Text marks: \(textMarks)",
            "Setlists: \(setlistsCreated) created, \(setlistsAlreadyPresent.count) already present",
        ]
        if !setlistItemsSkipped.isEmpty { lines.append("Setlist items without a score (added as placeholders): \(setlistItemsSkipped.count)") }
        lines += unmappedFieldLines
        lines += skipped.map { "Skipped: \($0)" }
        if !warnings.isEmpty { lines.append("Warnings: \(warnings.count)") }
        return lines.joined(separator: "\n")
    }
}

/// Imports a forScore backup into the library. Scores are matched by filename, so the PDFs must
/// already be in Documents. Re-running replaces what an earlier run imported: the layers it created
/// are recorded in `forScoreImportedLayer` and deleted, with their images and marks, before the new
/// ones are written. Setlists that already exist by name are left alone.
struct ForScoreImporter: Sendable {
    typealias Progress = @Sendable (_ done: Int, _ total: Int) -> Void

    let store: ScoreStore
    let collections: CollectionsStore

    private struct PreparedMark {
        var content: String
        var x: Double
        var y: Double
        var size: Double
        var colour: String
    }

    private struct PreparedLayer {
        var page: Int
        var name: String
        var isVisible: Bool
        var forScoreID: String?
        var png: Data?
        var marks: [PreparedMark] = []
    }

    private struct PreparedScore {
        var layers: [PreparedLayer] = []
        var warnings: [String] = []
    }

    func importBackup(at url: URL, progress: Progress) async throws -> ForScoreImportSummary {
        try await store.rescan()
        let backup = try ForScoreBackup(data: Data(contentsOf: url, options: .mappedIfSafe))
        let library = try backup.library()
        let drawings = backup.pageDrawings()

        var summary = ForScoreImportSummary()
        if library.systemKeyCount > 0 { summary.skipped.append("\(library.systemKeyCount) forScore preference keys (&SYS;)") }
        if library.hasCustomStamps { summary.skipped.append("custom stamps") }

        let names = Set(library.scores.keys).union(drawings.keys).union(library.textAnnotations.keys).sorted()
        summary.scoresInBackup = names.count
        let scores = try await store.dbQueue.read { try Score.available.fetchAll($0) }
        let byFilename = Dictionary(scores.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, name) in names.enumerated() {
            progress(index + 1, names.count)
            guard let score = byFilename[name] else {
                summary.missingScores.append(name)
                continue
            }
            summary.scoresMatched += 1
            do {
                try await importScore(score, name: name, backup: backup, library: library, drawings: drawings[name] ?? [], into: &summary)
            } catch {
                summary.warnings.append("\(name): \(error.localizedDescription)")
            }
        }
        try await importSetlists(library.setlists, scoreIDs: byFilename.compactMapValues(\.id), into: &summary)
        return summary
    }

    // MARK: Scores

    private func importScore(
        _ score: Score, name: String, backup: ForScoreBackup, library: ForScoreLibrary,
        drawings: [ForScoreBackup.PageDrawing], into summary: inout ForScoreImportSummary
    ) async throws {
        let record = library.scores[name]
        let texts = library.textAnnotations[name] ?? [:]
        let fileURL = store.fileURL(for: score)
        let prepared = try await Task.detached(priority: .userInitiated) {
            try Self.prepare(fileURL: fileURL, backup: backup, drawings: drawings, texts: texts)
        }.value
        summary.warnings += prepared.warnings.map { "\(name): \($0)" }

        let scoreID = score.id ?? 0
        let unmapped = try await store.dbQueue.write { db -> [String] in
            guard var current = try Score.available.filter(Column("id") == scoreID).fetchOne(db),
                  current.filename == score.filename, current.sha256 == score.sha256 else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            var unmapped: [String] = []
            if let record {
                unmapped = Self.apply(record, to: &current)
                try current.update(db)
            }
            try db.execute(
                sql: "DELETE FROM annotationLayer WHERE scoreID = ? AND id IN (SELECT layerID FROM forScoreImportedLayer)",
                arguments: [scoreID])
            try Self.insert(prepared.layers, scoreID: scoreID, db)
            return unmapped
        }
        for field in unmapped { summary.unmappedFields[field, default: 0] += 1 }
        summary.layers += prepared.layers.count
        summary.textMarks += prepared.layers.reduce(0) { $0 + $1.marks.count }
    }

    private static func apply(_ record: ForScoreScoreRecord, to score: inout Score) -> [String] {
        if let title = record.title, !title.isEmpty { score.title = title }
        if let added = record.added { score.addedAt = added }
        return record.fields.filter { !applyField($0.key, $0.value, to: &score) }.keys.sorted()
    }

    private static func applyField(_ name: String, _ value: PlistValue, to score: inout Score) -> Bool {
        func text() -> String? {
            if let string = value.string { return string.isEmpty ? nil : string }
            let items = (value.array ?? []).compactMap(\.string).filter { !$0.isEmpty }
            return items.isEmpty ? nil : items.joined(separator: ", ")
        }
        switch name.lowercased() {
        case "bpm": guard let number = value.int else { return false }; score.tempo = number
        case "composer", "composers": guard let value = text() else { return false }; score.composer = value
        case "genre", "genres": guard let value = text() else { return false }; score.genres = value
        case "keywords", "tags": guard let value = text() else { return false }; score.tags = value
        case "labels", "label": guard let value = text() else { return false }; score.labels = value
        case "reference": guard let value = text() else { return false }; score.reference = value
        case "key", "musicalkey": guard let value = text() else { return false }; score.musicalKey = value
        case "rating": guard let number = value.int else { return false }; score.rating = number
        case "difficulty": guard let number = value.int else { return false }; score.difficulty = number
        case "duration": guard let number = value.int else { return false }; score.durationSeconds = number
        default: return false
        }
        return true
    }

    private static func insert(_ layers: [PreparedLayer], scoreID: Int64, _ db: Database) throws {
        let now = Date()
        var positions: [Int: Int] = [:]
        for prepared in layers {
            let position = positions[prepared.page, default: 0]
            positions[prepared.page] = position + 1
            var layer = AnnotationLayer(
                id: nil, scoreID: scoreID, page: prepared.page, name: prepared.name, position: position,
                isVisible: prepared.isVisible, createdAt: now)
            try layer.insert(db)
            guard let layerID = layer.id else { continue }
            try db.execute(sql: "INSERT INTO forScoreImportedLayer (layerID) VALUES (?)", arguments: [layerID])
            if let png = prepared.png {
                try AnnotationImageRecord(layerID: layerID, page: prepared.page, data: png).insert(db)
            }
            for mark in prepared.marks {
                var row = AnnotationMark(
                    id: nil, layerID: layerID, page: prepared.page, kind: .text, content: mark.content,
                    x: mark.x, y: mark.y, size: mark.size, colour: mark.colour)
                try row.insert(db)
            }
        }
    }

    // MARK: Preparation (off the database)

    private static func prepare(
        fileURL: URL, backup: ForScoreBackup, drawings: [ForScoreBackup.PageDrawing],
        texts: [Int: [ForScoreTextAnnotation]]
    ) throws -> PreparedScore {
        var result = PreparedScore()
        let pages = Set(drawings.map(\.page)).union(texts.keys).sorted()
        guard !pages.isEmpty else { return result }
        guard let document = PDFDocument(url: fileURL) else {
            result.warnings.append("PDF could not be opened, annotations skipped")
            return result
        }
        let drawingsByPage = Dictionary(drawings.map { ($0.page, $0) }, uniquingKeysWith: { first, _ in first })
        for page in pages {
            guard let pdfPage = document.page(at: page - 1) else {
                result.warnings.append("page \(page) is beyond the PDF's \(document.pageCount) pages")
                continue
            }
            let canvas = ForScoreCanvas(page: pageSize(pdfPage))
            var layers: [PreparedLayer] = []
            if let drawing = drawingsByPage[page] {
                do {
                    for layer in try backup.layers(of: drawing) {
                        layers.append(PreparedLayer(
                            page: page - 1, name: layer.name, isVisible: layer.isVisible, forScoreID: layer.layerID,
                            png: layer.png.flatMap { ForScoreImage.cropToPage($0, canvas: canvas) }))
                    }
                } catch {
                    result.warnings.append("page \(page) drawing: \(error.localizedDescription)")
                }
            }
            for annotation in texts[page] ?? [] {
                let placement = canvas.placement(of: annotation)
                let mark = PreparedMark(
                    content: annotation.text, x: placement.x, y: placement.y, size: placement.size,
                    colour: ForScoreCanvas.hex(forColourNamed: annotation.colourName))
                let target = layers.firstIndex { $0.forScoreID != nil && $0.forScoreID == annotation.layerID }
                    ?? layers.firstIndex { $0.forScoreID == nil && $0.name == ForScoreBackup.layerArchiveName }
                if let target {
                    layers[target].marks.append(mark)
                } else {
                    layers.append(PreparedLayer(
                        page: page - 1, name: ForScoreBackup.layerArchiveName, isVisible: true, forScoreID: nil, png: nil, marks: [mark]))
                }
            }
            result.layers += layers.filter { $0.png != nil || !$0.marks.isEmpty }
        }
        return result
    }

    private static func pageSize(_ page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
    }

    // MARK: Setlists

    private func importSetlists(
        _ setlists: [ForScoreSetlist], scoreIDs: [String: Int64], into summary: inout ForScoreImportSummary
    ) async throws {
        var existing = Set(try await store.dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT title FROM setlist WHERE isFolder = 0")
        })
        for setlist in setlists {
            guard !existing.contains(setlist.name) else {
                summary.setlistsAlreadyPresent.append(setlist.name)
                continue
            }
            var entries: [(scoreID: Int64?, placeholderTitle: String?)] = []
            for entry in setlist.entries {
                if let id = scoreIDs[entry.filename] {
                    entries.append((id, nil))
                } else {
                    entries.append((nil, entry.title))
                    summary.setlistItemsSkipped.append("\(setlist.name): \(entry.filename)")
                }
            }
            let created = try await collections.createSetlist(title: setlist.name)
            if let id = created.id, !entries.isEmpty { try await collections.replaceItems(in: id, with: entries) }
            existing.insert(setlist.name)
            summary.setlistsCreated += 1
        }
    }
}

/// Crops forScore's fixed-size canvas image down to the PDF page rect.
enum ForScoreImage {
    static func cropToPage(_ png: Data, canvas: ForScoreCanvas) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            let imageSize = CGSize(width: image.width, height: image.height)
            let rect = canvas.fittedRect(in: imageSize).integral.intersection(CGRect(origin: .zero, size: imageSize))
            guard rect.width >= 1, rect.height >= 1,
                  let context = CGContext(
                    data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let pixels = context.data
            else { return nil }
            context.draw(image, in: CGRect(x: -rect.minX, y: -(imageSize.height - rect.maxY), width: imageSize.width, height: imageSize.height))
            let bytes = pixels.assumingMemoryBound(to: UInt8.self)
            let rowBytes = context.bytesPerRow
            var hasInk = false
            scan: for row in 0..<context.height {
                for column in 0..<context.width where bytes[row * rowBytes + column * 4 + 3] != 0 {
                    hasInk = true
                    break scan
                }
            }
            guard hasInk, let cropped = context.makeImage() else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, cropped, nil)
            return CGImageDestinationFinalize(destination) ? output as Data : nil
        }
    }
}
