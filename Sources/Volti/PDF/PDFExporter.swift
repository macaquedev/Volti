import Foundation
import GRDB
@preconcurrency import PDFKit
import PencilKit
import UIKit

/// Only a disposable copy is sent to another app. The result owns its
/// temporary directory until the system share or print activity completes.
struct ExportedFile: Sendable, Identifiable {
    enum Kind: String { case pdf, score = "4sc", setlist = "4ss", csv }

    let url: URL
    let annotationCount: Int
    var id: URL { url }

    init(data: Data, title: String, kind: Kind, pageCount: Int = 0, annotationCount: Int = 0) throws {
        let url = GeneratedPDF.temporaryURL(named: title, extension: kind.rawValue)
        do {
            try data.write(to: url, options: .withoutOverwriting)
            if kind == .pdf {
                guard pageCount > 0, let document = PDFDocument(url: url), document.pageCount == pageCount else {
                    throw PDFError("The exported PDF could not be opened with all its pages.")
                }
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
    ) async throws -> ExportedFile {
        guard pages == nil || scores.count == 1 else { throw PDFError("Select a score to export.") }
        return try await exportPDF(items: scores.map { .score($0, pages: pages) }, named: title,
                                   annotated: annotated, aspect: aspect)
    }

    /// Only explicit export requests produce a PDF. Local drawing, metadata and layer
    /// edits stay in the database and never enqueue writes to the source.
    nonisolated func exportPDF(
        items: [PDFExportItem], named title: String, annotated: Bool, aspect: PDFExportAspect = .standard
    ) async throws -> ExportedFile {
        let output = try await renderPDF(items: items, title: title, annotated: annotated, aspect: aspect)
        return try ExportedFile(data: output.data, title: title, kind: .pdf,
                                pageCount: output.pageCount, annotationCount: output.annotationCount)
    }

    /// Archive payloads are rendered directly in memory. Unmarked scores can
    /// keep their original bytes when metadata travels in the enclosing record.
    nonisolated func renderPDF(
        items: [PDFExportItem], title: String, annotated: Bool, aspect: PDFExportAspect,
        preserveUnmarked: Bool = false
    ) async throws -> (data: Data, pageCount: Int, annotationCount: Int) {
        guard !items.isEmpty else { throw PDFError("Select a score to export.") }
        // A changed bookmark can still point at identical PDF bytes. Verify the
        // captured spans and parent generations together before reading any files.
        let bookmarks = items.compactMap { item -> Score? in
            guard case .score(let score, _) = item, score.isBookmark else { return nil }
            return score
        }
        if !bookmarks.isEmpty {
            try await dbQueue.read { db in
                for score in bookmarks { _ = try score.currentDocument(in: db) }
            }
        }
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
                guard score.id != nil, !score.isDeleted else { throw PDFError("The score is no longer in the library.") }
                let selection = try PDFExportPages(score: score, pages: pages)
                let start = output.pageCount
                let data = try documentSource(for: score).data()
                if !score.isBookmark, items.count == 1, selection.relative == 0..<score.pageCount {
                    // Keep the original document, including forms, links and third-party annotations.
                    original = (data, score.pageCount)
                } else {
                    try output.append(file: PDFFile(bytes: [UInt8](data)), pages: selection.physical)
                }
                if annotated {
                    let saved = try await snapshots.next(for: score)
                    let drafts = try await PDFAnnotationExport.drafts(from: saved.snapshot, pages: selection, start: start)
                    if saved.first { export.layers += drafts.layers }
                    export.annotations += drafts.annotations
                    if items.count == 1 {
                        let keywords = score.tagList + score.genreList
                        export.metadata = PDFMetadataDraft(
                            title: title, author: score.composerList.first,
                            keywords: keywords.isEmpty ? nil : keywords.joined(separator: ", "),
                            pageLabels: score.firstPageNumber.map { _ in score.numbering.pdfLabels(in: selection.relative) })
                    }
                }
            }
        }
        let pageCount = original?.count ?? output.pageCount
        var data = try original?.data ?? output.document(includeSourceInfo: bookmarks.isEmpty)
        if annotated, !preserveUnmarked || !export.annotations.isEmpty {
            export.fixedSizePages = output.placeholderPages
            let file = try PDFFile(bytes: [UInt8](data))
            guard try file.pages().count == pageCount else { throw PDFError("The page count changed. Reopen the score.") }
            data.append(try PDFAnnotationWriter.update(for: file, export: export, compress: PDFFlate.compress))
        }
        try Task.checkCancellation()
        return (data, pageCount, export.annotations.count)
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
    static func drafts(from snapshot: AnnotationSnapshot, pages: PDFExportPages, start: Int) async throws -> Self {
        let layers = snapshot.layers
        let marks = Dictionary(grouping: snapshot.marks) { DrawingKey(layerID: $0.layerID, page: $0.page) }
        var export = Self()
        export.layers = layers.compactMap { layer in
            layer.id.map { PDFLayerDraft(id: $0, name: layer.name, isVisible: layer.isVisible) }
        }
        let populated = Set(snapshot.images.keys).union(snapshot.drawings.keys).union(marks.keys)
        for page in Set(populated.map(\.page)).sorted() {
            guard let destination = pages.destination(for: page, start: start) else { continue }
            for layer in layers where layer.applies(to: page) {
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
                            drafts.append(contentsOf: AnnotationAppearance.ink(
                                stroke, layerID: id, page: destination, index: index))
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
}
