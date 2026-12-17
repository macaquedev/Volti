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

/// Match by filename and replace only verified, unedited imports. Setlists
/// that already exist by name are left alone.
struct ForScoreImporter: Sendable {
    typealias Progress = @Sendable (_ done: Int, _ total: Int) -> Void

    let store: ScoreStore
    let collections: CollectionsStore

    func importBackup(at url: URL, progress: Progress) async throws -> ForScoreImportSummary {
        try await store.rescan()
        let backup = try ForScoreBackup(data: Data(contentsOf: url, options: .mappedIfSafe))
        let library = try backup.library()
        let drawings = try backup.pageDrawings()

        var summary = ForScoreImportSummary()
        if library.systemKeyCount > 0 { summary.skipped.append("\(library.systemKeyCount) forScore preference keys (&SYS;)") }
        if library.hasCustomStamps { summary.skipped.append("custom stamps") }

        let names = Set(library.scores.keys).union(drawings.keys).union(library.textAnnotations.keys)
            .union(library.invalidTextScores).sorted()
        summary.scoresInBackup = names.count
        let scores = try await store.dbQueue.read { try Score.available.fetchAll($0) }
        var byFilename = Dictionary(scores.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })

        for (index, name) in names.enumerated() {
            try Task.checkCancellation()
            progress(index + 1, names.count)
            guard let score = byFilename[name] else {
                summary.missingScores.append(name)
                continue
            }
            summary.scoresMatched += 1
            do {
                // A backup can restore the date added. Bind later setlist links to
                // precisely the generation we wrote, never an unrelated rescan.
                byFilename[name] = try await importScore(
                    score, name: name, backup: backup, library: library, drawings: drawings[name] ?? [], into: &summary
                )
            } catch {
                summary.warnings.append("\(name): \(error.localizedDescription)")
            }
        }
        try await importSetlists(library.setlists, matching: byFilename, into: &summary)
        return summary
    }

    // MARK: Scores

    private func importScore(
        _ score: Score, name: String, backup: ForScoreBackup, library: ForScoreLibrary,
        drawings: [ForScoreBackup.PageDrawing], into summary: inout ForScoreImportSummary
    ) async throws -> Score {
        let record = library.scores[name]
        let texts = library.textAnnotations[name] ?? [:]
        guard !library.invalidTextScores.contains(name) else {
            throw PlistError(message: "Could not read every text annotation.")
        }
        let source = store.pdfSource(for: score)
        let prepared = try await Task.detached(priority: .userInitiated) {
            try ForScoreImportLayers.prepare(pdf: source.data(), drawings: drawings,
                                             texts: texts, read: backup.layers(of:))
        }.value
        try Task.checkCancellation()

        let scoreID = score.id ?? 0
        let (saved, unmapped) = try await store.dbQueue.write { db -> (Score, [String]) in
            var current = try score.currentDocument(in: db)
            var unmapped: [String] = []
            if let record {
                unmapped = record.apply(to: &current)
                try current.update(db)
            }
            try prepared.replace(scoreID: scoreID, in: db)
            return (current, unmapped)
        }
        for field in unmapped { summary.unmappedFields[field, default: 0] += 1 }
        summary.layers += prepared.layers.count
        summary.textMarks += prepared.layers.reduce(0) { $0 + $1.marks.count }
        return saved
    }

    // MARK: Setlists

    private func importSetlists(
        _ setlists: [ForScoreSetlist], matching scores: [String: Score], into summary: inout ForScoreImportSummary
    ) async throws {
        for setlist in setlists {
            try Task.checkCancellation()
            guard let missing = try await collections.importBackupSetlist(setlist, matching: scores) else {
                summary.setlistsAlreadyPresent.append(setlist.name)
                continue
            }
            summary.setlistItemsSkipped += missing.map { "\(setlist.name): \($0)" }
            summary.setlistsCreated += 1
        }
    }
}

/// Apple framework boundary shared by backup and share imports.
struct ForScoreImportDocument {
    private let document: PDFDocument

    init(data: Data) throws {
        guard let document = PDFDocument(data: data), !document.isLocked else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.document = document
    }

    func pageSize(_ index: Int) throws -> CGSize {
        guard index < document.pageCount, let page = document.page(at: index) else {
            throw PlistError(message: "Page \(index + 1) is outside the PDF.")
        }
        let bounds = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
    }

    /// Only a successfully decoded, fully transparent page produces nil.
    static func cropToPage(_ png: Data, canvas: ForScoreCanvas) throws -> Data? {
        try autoreleasepool {
            guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                  CGImageSourceGetCount(source) == 1,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
            else { throw CocoaError(.fileReadCorruptFile) }
            let imageSize = CGSize(width: image.width, height: image.height)
            let rect = canvas.fittedRect(in: imageSize).integral.intersection(CGRect(origin: .zero, size: imageSize))
            guard rect.width >= 1, rect.height >= 1,
                  let context = CGContext(
                    data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let pixels = context.data
            else { throw CocoaError(.fileReadCorruptFile) }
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
            guard hasInk else { return nil }
            guard let cropped = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, cropped, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            return output as Data
        }
    }
}
