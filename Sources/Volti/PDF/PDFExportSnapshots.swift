/// One occurrence in the output, including repeated scores and bookmark ranges.
/// Page ranges are zero-based, half-open physical pages.
enum PDFExportItem: Sendable {
    case score(Score, pages: Range<Int>? = nil)
    case placeholder(String)
}

/// One export owns one saved version of each score. A repeated score can
/// include different bookmark ranges, separated by other scores and cues.
struct PDFExportSnapshots {
    private let store: AnnotationStore
    private var remaining: [Int64: Int] = [:]
    private var saved: [Int64: AnnotationSnapshot] = [:]

    init(items: [PDFExportItem], store: AnnotationStore) {
        self.store = store
        for case let .score(score, _) in items {
            if let id = score.id { remaining[id, default: 0] += 1 }
        }
    }

    mutating func next(scoreID: Int64) async throws -> (snapshot: AnnotationSnapshot, first: Bool) {
        let previous = saved[scoreID]
        let snapshot: AnnotationSnapshot
        if let previous {
            snapshot = previous
        } else {
            snapshot = try await store.load(scoreID: scoreID)
        }
        // Single occurrences never enter the cache. Release large drawing
        // and image blobs as soon as the final occurrence has consumed them.
        let count = remaining[scoreID, default: 1] - 1
        remaining[scoreID] = count
        saved[scoreID] = count > 0 ? snapshot : nil
        return (snapshot, previous == nil)
    }
}
