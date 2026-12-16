import Compression
import Foundation
@preconcurrency import PDFKit
import PencilKit
import UIKit

/// A disposable copy. The library's URL is never handed to a share extension.
struct ExportedPDF: Sendable {
    let url: URL
    let annotationCount: Int

    fileprivate init(data: Data, title: String, pageCount: Int, annotationCount: Int) throws {
        let url = GeneratedPDF.temporaryURL(named: title)
        do {
            try data.write(to: url, options: .withoutOverwriting)
            guard let document = PDFDocument(url: url), pageCount > 0, document.pageCount == pageCount else {
                throw PDFError("The exported PDF could not be opened with all its pages.")
            }
        } catch {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            throw error
        }
        self.url = url
        self.annotationCount = annotationCount
    }

    func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

extension ScoreStore {
    nonisolated func exportPDF(
        _ scores: [Score], named title: String, annotated: Bool,
        pages: Range<Int>? = nil, aspect: PDFExportAspect = .standard
    ) async throws -> ExportedPDF {
        guard pages == nil || scores.count == 1 else { throw PDFError("Select a score to export.") }
        return try await exportPDF(items: scores.map { .score($0, pages: pages) }, named: title,
                                   annotated: annotated, aspect: aspect)
    }

    /// Only explicit export requests produce a PDF. Local drawing, metadata and layer
    /// edits stay in the database and never enqueue writes to the source.
    nonisolated func exportPDF(
        items: [PDFExportItem], named title: String, annotated: Bool, aspect: PDFExportAspect = .standard
    ) async throws -> ExportedPDF {
        guard !items.isEmpty else { throw PDFError("Select a score to export.") }
        var export = PDFAnnotationExport(metadata: PDFMetadataDraft(title: title), aspect: aspect)
        var snapshots = PDFExportSnapshots(items: items, store: AnnotationStore(dbQueue: dbQueue))
        var output = PDFPageAssembly()
        var original: (data: Data, count: Int)?
        for item in items {
            try Task.checkCancellation()
            switch item {
            case .placeholder(let label):
                let data = await Self.placeholderPDF(label)
                try output.appendPlaceholder(data)
            case .score(let score, let pages):
                guard let id = score.id, !score.isDeleted else { throw PDFError("The score is no longer in the library.") }
                let range = pages ?? 0..<score.pageCount
                guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= score.pageCount else {
                    throw PDFError("The page range is outside the score.")
                }
                let start = output.pageCount
                let data = try pdfSource(for: score).data()
                if items.count == 1, range == 0..<score.pageCount {
                    // Keep the original document, including forms, links and third-party annotations.
                    original = (data, score.pageCount)
                } else {
                    try output.append(file: PDFFile(bytes: [UInt8](data)), pages: range)
                }
                if annotated {
                    let saved = try await snapshots.next(scoreID: id)
                    let drafts = try await PDFAnnotationExport.drafts(from: saved.snapshot, pages: range, start: start)
                    if saved.first { export.layers += drafts.layers }
                    export.annotations += drafts.annotations
                    if items.count == 1 {
                        let keywords = score.tagList + score.genreList
                        export.metadata = PDFMetadataDraft(
                            title: title, author: score.composerList.first,
                            keywords: keywords.isEmpty ? nil : keywords.joined(separator: ", "),
                            pageLabels: score.firstPageNumber.map { _ in score.numbering.pdfLabels(in: range) })
                    }
                }
            }
        }
        let pageCount = original?.count ?? output.pageCount
        var data = try original?.data ?? output.document()
        if annotated {
            export.fixedSizePages = output.placeholderPages
            let file = try PDFFile(bytes: [UInt8](data))
            guard try file.pages().count == pageCount else { throw PDFError("The page count changed. Reopen the score.") }
            data.append(try PDFAnnotationWriter.update(for: file, export: export, compress: PDFAnnotationExport.deflate))
        }
        try Task.checkCancellation()
        return try ExportedPDF(data: data, title: title, pageCount: pageCount, annotationCount: export.annotations.count)
    }

    /// forScore's setlist placeholder is a US Letter sheet with one centered
    /// label starting 300 points from the top. Draw text directly into Quartz
    /// so Unicode titles remain selectable, including when the sheet is merged.
    @MainActor private static func placeholderPDF(_ title: String) -> Data {
        let sheet = CGRect(x: 0, y: 0, width: 612, height: 792)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let label = NSAttributedString(string: title, attributes: [
            .font: UIFont.systemFont(ofSize: 20, weight: .semibold),
            .foregroundColor: UIColor(red: 0.447, green: 0.478, blue: 0.533, alpha: 0.5),
            .paragraphStyle: paragraph,
        ])
        return UIGraphicsPDFRenderer(bounds: sheet).pdfData { context in
            context.beginPage()
            label.draw(with: CGRect(x: 36, y: 300, width: sheet.width - 72, height: sheet.height - 336),
                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
    }
}

private extension PDFAnnotationExport {
    static func drafts(from snapshot: AnnotationSnapshot, pages: Range<Int>, start: Int) async throws -> Self {
        let layers = snapshot.layers
        let marks = Dictionary(grouping: snapshot.marks) { DrawingKey(layerID: $0.layerID, page: $0.page) }
        var export = Self()
        export.layers = layers.compactMap { layer in
            layer.id.map { PDFLayerDraft(id: $0, name: layer.name, isVisible: layer.isVisible) }
        }
        let populated = Set(snapshot.images.keys).union(snapshot.drawings.keys).union(marks.keys)
        for page in Set(populated.map(\.page)).sorted() where pages.contains(page) {
            let destination = start + page - pages.lowerBound
            for layer in layers where layer.page == nil || layer.page == page {
                guard let id = layer.id else { continue }
                let key = DrawingKey(layerID: id, page: page)
                guard populated.contains(key) else { continue }
                try Task.checkCancellation()
                if let data = snapshot.images[key] {
                    guard let image = RasterImage.decode(data) else { throw PDFError("Could not read an annotation image.") }
                    if let encoded = try AnnotationImageEncoder.encode(image) {
                        let scale = AnnotationSpace.width / CGFloat(image.width)
                        let rect = encoded.crop.applying(CGAffineTransform(scaleX: scale, y: scale))
                        var draft = await AnnotationAppearance.imageDraft(encoded.image, in: rect)
                        draft.name = await AnnotationAppearance.name(layerID: id, page: destination, kind: "image")
                        draft.layerID = id
                        draft.page = destination
                        draft.contents = "Volti image layer"
                        draft.stampName = "VoltiImage"
                        export.annotations.append(draft)
                    }
                }
                let drawings = snapshot.drawings[key]
                let additions = try await MainActor.run {
                    var drafts: [PDFAnnotationDraft] = []
                    if let drawings {
                        let drawing = try PKDrawing(data: drawings)
                        for (index, stroke) in drawing.strokes.enumerated() {
                            if let draft = AnnotationAppearance.ink(stroke, layerID: id, page: destination, index: index) {
                                drafts.append(draft)
                            }
                        }
                    }
                    for mark in marks[key] ?? [] {
                        if mark.kind == .text, mark.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            continue
                        }
                        guard let draft = AnnotationAppearance.mark(mark, layerID: id, page: destination) else {
                            throw PDFError("Could not export a mark on page \(page + 1).")
                        }
                        drafts.append(draft)
                    }
                    return drafts
                }
                export.annotations += additions
            }
        }
        return export
    }

    /// zlib-wrapped deflate, as `/FlateDecode` expects.
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 1024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        var result = Data([0x78, 0x9C])
        result.append(output.prefix(written))
        result.append(contentsOf: PDFFlate.adler32BigEndian(data))
        return result
    }
}
