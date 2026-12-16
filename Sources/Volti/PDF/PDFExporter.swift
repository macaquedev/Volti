import Compression
import Foundation
@preconcurrency import PDFKit
import PencilKit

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
    /// Only explicit export requests produce a PDF. Local drawing, metadata and layer
    /// edits stay in the database and never enqueue writes to the source.
    nonisolated func exportPDF(
        _ scores: [Score], named title: String, annotated: Bool, pages: Range<Int>? = nil
    ) async throws -> ExportedPDF {
        guard !scores.isEmpty, pages == nil || scores.count == 1 else { throw PDFError("Select a score to export.") }
        var export = PDFAnnotationExport()
        let output = PDFDocument()
        var sourceData: Data?
        var pageCount = 0
        for score in scores {
            try Task.checkCancellation()
            guard let id = score.id, !score.isDeleted else { throw PDFError("The score is no longer in the library.") }
            let range = pages ?? 0..<score.pageCount
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= score.pageCount else {
                throw PDFError("The page range is outside the score.")
            }
            let source = pdfSource(for: score)
            if scores.count == 1, range == 0..<score.pageCount {
                // Keep the original document, including forms, links and third-party annotations.
                sourceData = try source.data()
            } else {
                // Only requested pages can be present in a subset, including in older revisions.
                guard let document = try source.document(), document.pageCount == score.pageCount else {
                    throw PDFError("Could not open \(score.filename).")
                }
                for index in range {
                    try Task.checkCancellation()
                    guard let page = document.page(at: index)?.copy() as? PDFPage else {
                        throw PDFError("Could not export page \(index + 1) of \(score.filename).")
                    }
                    output.insert(page, at: output.pageCount)
                }
            }
            if annotated {
                let snapshot = try await AnnotationStore(dbQueue: dbQueue).load(scoreID: id)
                let drafts = try await PDFAnnotationExport.drafts(from: snapshot, pages: range, start: pageCount)
                // A setlist can contain the same score multiple times.
                let known = Set(export.layers.map(\.id))
                export.layers += drafts.layers.filter { !known.contains($0.id) }
                export.annotations += drafts.annotations
            }
            pageCount += range.count
        }
        guard var data = sourceData ?? output.dataRepresentation() else { throw PDFError("Could not assemble the PDF.") }
        if annotated {
            let single = scores.count == 1 ? scores.first : nil
            let keywords = single.map { $0.tagList + $0.genreList } ?? []
            export.metadata = PDFMetadataDraft(
                title: title, author: single?.composerList.first,
                keywords: keywords.isEmpty ? nil : keywords.joined(separator: ", "),
                pageLabels: single?.firstPageNumber.map { PageNumbering(first: $0, count: pageCount).pdfLabels })
            let file = try PDFFile(bytes: [UInt8](data))
            guard try file.pages().count == pageCount else { throw PDFError("The page count changed. Reopen the score.") }
            data.append(try PDFAnnotationWriter.update(for: file, export: export, compress: PDFAnnotationExport.deflate))
        }
        try Task.checkCancellation()
        return try ExportedPDF(data: data, title: title, pageCount: pageCount, annotationCount: export.annotations.count)
    }
}

private extension PDFAnnotationExport {
    static func drafts(from snapshot: AnnotationSnapshot, pages: Range<Int>, start: Int) async throws -> Self {
        let layers = snapshot.layers.sorted {
            ($0.isScoreLayer ? 0 : 1, $0.position, $0.id ?? 0) < ($1.isScoreLayer ? 0 : 1, $1.position, $1.id ?? 0)
        }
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
                    if let encoded = AnnotationImageEncoder.encode(image) {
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
