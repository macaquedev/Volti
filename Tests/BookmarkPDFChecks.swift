import Foundation

// Stand-ins for GRDB and the saved PencilKit drawings. Share one physical
// document revision between independent logical entries.
struct Score: Sendable {
    let id: Int64?
    let pageCount: Int
    var bookmarkStart: Int?
    var bookmarkEnd: Int?
    var isBookmark: Bool { id != documentID }
    var documentID: Int64? { 7 }
    var documentAddedAt = Date(timeIntervalSince1970: 42)
    var sha256 = "fixture"
    var parentFilename: String? = "source.pdf"
    var parentScoreID: Int64? { documentID }
    var parentAddedAt: Date? { documentAddedAt }
    var legacyPDFLength: Int64?
    var documentRange: Range<Int> {
        let offset = bookmarkStart ?? 0
        guard offset >= 0, pageCount >= 0, pageCount <= Int.max - offset else { return 0..<0 }
        return offset..<(offset + pageCount)
    }
}

struct ScoreStore {
    let documentsURL: URL
    func fileURL(for score: Score) -> URL {
        precondition(!score.isBookmark)
        return documentsURL.appendingPathComponent("source.pdf")
    }
}

enum FileHash {
    static func sha256(of data: Data) -> String { data.base64EncodedString() }
}

struct AnnotationDocument: Equatable, Sendable {
    let scoreID: Int64
    let sha256: String
    let addedAt: Date
}

struct AnnotationSnapshot: Sendable {
    let markedPages = 0..<5
}

enum ReaderStorage {
    enum Conflict: Error { case score }
}

actor AnnotationStore {
    private(set) var reads = 0
    func load(_ document: AnnotationDocument) throws -> AnnotationSnapshot {
        precondition(document == AnnotationDocument(scoreID: 7, sha256: "fixture", addedAt: Date(timeIntervalSince1970: 42)))
        reads += 1
        return AnnotationSnapshot()
    }
}

#if !PDF_HOST_BATCH
@main
#endif
struct BookmarkPDFChecks {
    static func main() async throws {
        let paths = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }

        let parent = Score(id: 7, pageCount: 5)
        let item = Score(id: 8, pageCount: 2, bookmarkStart: 2, bookmarkEnd: 3)
        let page = Score(id: 9, pageCount: 1, bookmarkStart: 1)
        let library = ScoreStore(documentsURL: paths[0].deletingLastPathComponent())
        let original = try Data(contentsOf: paths[0])
        var entry = item
        entry.sha256 = FileHash.sha256(of: original)
        let full = try library.documentSource(for: entry).data()
        precondition(full == original)
        let file = try PDFFile(bytes: Array(full))
        let encoded = try JSONEncoder().encode(library.pdfSource(for: entry))
        let scoped = try JSONDecoder().decode(PDFSource.self, from: encoded)
        // A range edit in a live tab keeps both the score ID and parent digest.
        // Document search must discard snippets from the old relative pages.
        var shifted = entry
        shifted.bookmarkStart = 1
        shifted.bookmarkEnd = 2
        let revised = library.pdfSource(for: shifted)
        precondition(scoped.pages == 2..<4 && revised.pages == 1..<3)
        precondition(Set([scoped, library.pdfSource(for: entry), revised]).count == 2)
        let revisedData = try revised.data()
        let scopedData = try scoped.data()
        precondition(revisedData != scopedData)
        try scopedData.write(to: paths[2], options: .withoutOverwriting)
        entry.parentFilename = nil
        precondition((try? library.pdfSource(for: entry).data()) == nil)
        for selection in [-1..<1, 1..<1, 1..<3] {
            precondition((try? PDFExportPages(score: item, pages: selection)) == nil)
        }
        // A missing start must fail even when the default zero offset fits the end.
        let invalidBounds: [(Int?, Int?)] = [(nil, 1), (2, 4), (2, nil), (-1, 3), (1, 3), (Int.max, 3)]
        for (start, end) in invalidBounds {
            var stale = shifted
            stale.bookmarkStart = start
            stale.bookmarkEnd = end
            precondition((try? PDFExportPages(score: stale, pages: nil)) == nil)
            for source in [library.pdfSource(for: stale), library.documentSource(for: stale)] {
                precondition(source.pages == 0..<0)
                precondition((try? source.data()) == nil)
            }
        }

        // The same Item first lands below its physical offset, then above it.
        let items: [PDFExportItem] = [.score(item), .score(page), .score(item),
                                      .score(item, pages: 1..<2), .score(parent, pages: 1..<2)]
        let store = AnnotationStore()
        var snapshots = PDFExportSnapshots(items: items, store: store)
        var assembly = PDFPageAssembly()
        var export = PDFAnnotationExport(aspect: .standard)
        for case let .score(score, pages) in items {
            let scope = try PDFExportPages(score: score, pages: pages)
            let start = assembly.pageCount
            try assembly.append(file: file, pages: scope.physical)
            let saved = try await snapshots.next(for: score)
            precondition(saved.first == (start == 0))
            if saved.first { export.layers.append(PDFLayerDraft(id: 7, name: "Ink", isVisible: true)) }
            for source in saved.snapshot.markedPages {
                guard let target = scope.destination(for: source, start: start) else { continue }
                // Width identifies the originating physical mark independently of page text.
                let width = Double(source + 1)
                let path = "1 0 0 RG \(width) w 100 100 m 200 100 l S"
                export.annotations.append(PDFAnnotationDraft(
                    subtype: .ink, name: "volti:7:\(target):ink", layerID: 7, page: target,
                    bounds: CGRect(x: 95, y: 95, width: 110, height: 10),
                    appearance: PDFAppearanceDraft(content: Data(path.utf8)), colour: [1, 0, 0],
                    inkList: [[CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)]], lineWidth: width))
            }
        }
        let reads = await store.reads
        precondition(reads == 1 && export.annotations.count == 7)
        var data = try assembly.document()
        let output = try PDFFile(bytes: Array(data))
        data.append(try PDFAnnotationWriter.update(for: output, export: export, compress: PDFFlate.compress))
        try data.write(to: paths[1], options: .withoutOverwriting)

        var stale = item
        stale.documentAddedAt = Date(timeIntervalSince1970: 43)
        var mixed = PDFExportSnapshots(items: [.score(parent), .score(stale)], store: store)
        _ = try await mixed.next(for: parent)
        do {
            _ = try await mixed.next(for: stale)
            preconditionFailure("A changed parent reused the snapshot")
        } catch ReaderStorage.Conflict.score {}
    }
}
