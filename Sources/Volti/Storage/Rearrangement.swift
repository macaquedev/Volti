import Foundation

/// One draft can reference a PDF many times. Parse each verified source once,
/// retaining separate identities even when two scores have identical PDF bytes.
struct Rearrangement {
    typealias Placements = [Int64: [Int: [AnnotationPageCopy]]]

    struct Section {
        let data: Data
        let sources: [CopySource]
        let placements: Placements
    }

    private enum Asset: Hashable {
        case score(Int64)
        case template(Data)
    }

    private let store: ScoreStore
    private let originalID: Int64
    private var documents: [Asset: PDFPageAssembly.Source] = [:]
    private var inputs: [Int64: CopySource] = [:]

    init(_ original: Score, in store: ScoreStore) throws {
        guard let id = original.id else { throw CocoaError(.fileReadNoSuchFile) }
        self.store = store
        originalID = id
        // Validate the primary even if every original page has been removed.
        _ = try load(original)
    }

    private static func read(_ bytes: Data) throws -> PDFPageAssembly.Source {
        let file = try PDFFile(bytes: [UInt8](bytes))
        guard file.trailer["Encrypt"] == nil else { throw PDFError("Protected PDFs cannot be rearranged.") }
        return try PDFPageAssembly.Source(file)
    }

    private mutating func load(_ score: Score) throws -> Asset {
        guard let id = score.id, !score.isDeleted, score.missingFilename == nil,
              score.filename == (score.filename as NSString).lastPathComponent else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let key = Asset.score(id)
        let source = store.pdfSource(for: score)
        if let cached = inputs[id] {
            guard store.pdfSource(for: cached.score) == source else { throw CocoaError(.fileReadUnknown) }
        } else {
            let input = try CopySource(score, store: store, offset: 0)
            documents[key] = try Self.read(source.data())
            inputs[id] = input
        }
        return key
    }

    mutating func section(_ pages: [RearrangementPage]) throws -> Section {
        guard !pages.isEmpty, let original = inputs[originalID] else { throw PDFError("Select at least one page.") }
        var sources = [original]
        var groups: [Asset: [(position: Int, page: Int, rotation: Int)]] = [:]
        var order: [Asset] = []
        var placements: Placements = [:]
        for (position, entry) in pages.enumerated() {
            try Task.checkCancellation()
            let asset: Asset, page: Int
            switch entry.source {
            case .score(let score, let index):
                asset = try load(score)
                page = index
            case .template(let data):
                asset = .template(data)
                if documents[asset] == nil {
                    let template = try Self.read(data)
                    guard template.pages.count == 1 else { throw PDFError("A template must contain exactly one page.") }
                    documents[asset] = template
                }
                page = 0
            }
            if groups[asset] == nil { order.append(asset) }
            groups[asset, default: []].append((position, page, entry.rotation))
        }

        var pdf = PDFPageAssembly()
        var sequence = Array(repeating: 0, count: pages.count)
        for asset in order {
            guard let source = documents[asset], let selections = groups[asset] else { throw CocoaError(.fileReadUnknown) }
            let first = pdf.pageCount
            try pdf.append(source, selecting: selections.map { ($0.page, $0.rotation) })
            if case .score(let id) = asset, id != originalID, let input = inputs[id] { sources.append(input) }
            for (index, selection) in selections.enumerated() {
                sequence[selection.position] = first + index
                if case .score(let id) = asset {
                    let geometry = source.pages[selection.page].geometry
                    let copy = try AnnotationPageCopy(page: selection.position, rotation: selection.rotation,
                                                      displayedSize: geometry.displayedSize)
                    placements[id, default: [:]][selection.page, default: []].append(copy)
                }
            }
        }
        return Section(data: try pdf.document(pageOrder: sequence, includeSourceInfo: false), sources: sources, placements: placements)
    }
}
