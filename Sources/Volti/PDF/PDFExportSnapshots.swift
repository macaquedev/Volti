/// One occurrence in the output, including repeated scores and bookmark ranges.
/// Page ranges are zero-based, half-open and relative to the selected entry.
enum PDFExportItem: Sendable {
    case score(Score, pages: Range<Int>? = nil)
    case placeholder(String)
}

/// The reader and printed numbering use entry-relative pages. Both the
/// original PDF and the saved annotations use the same physical page range.
struct PDFExportPages {
    let relative: Range<Int>
    let physical: Range<Int>

    init(score: Score, pages: Range<Int>?) throws {
        let document = score.documentRange
        guard !document.isEmpty, document.count == score.pageCount else {
            throw PDFError("The page range is outside the score.")
        }
        if score.isBookmark {
            guard let start = score.bookmarkStart, document.last == (score.bookmarkEnd ?? start) else {
                throw PDFError("The bookmark range is invalid.")
            }
        }
        let selection = pages ?? 0..<score.pageCount
        guard !selection.isEmpty, selection.lowerBound >= 0, selection.upperBound <= score.pageCount else {
            throw PDFError("The page range is outside the score.")
        }
        relative = selection
        physical = (document.lowerBound + selection.lowerBound)..<(document.lowerBound + selection.upperBound)
    }

    func destination(for page: Int, start: Int) -> Int? {
        guard physical.contains(page) else { return nil }
        return start + (page - physical.lowerBound)
    }
}

/// One export owns one saved version of each physical score. A repeated score can
/// include different bookmark ranges, separated by other scores and cues.
struct PDFExportSnapshots {
    private let store: AnnotationStore
    private var remaining: [Int64: Int] = [:]
    private var saved: [Int64: (document: AnnotationDocument, snapshot: AnnotationSnapshot)] = [:]

    init(items: [PDFExportItem], store: AnnotationStore) {
        self.store = store
        for case let .score(score, _) in items {
            if let id = score.documentID { remaining[id, default: 0] += 1 }
        }
    }

    mutating func next(for score: Score) async throws -> (snapshot: AnnotationSnapshot, first: Bool) {
        guard let scoreID = score.documentID else { throw ReaderStorage.Conflict.score }
        let document = AnnotationDocument(scoreID: scoreID, sha256: score.sha256, addedAt: score.documentAddedAt)
        let previous = saved[scoreID]
        let snapshot: AnnotationSnapshot
        if let previous {
            // A restored library can reuse an ID even for identical PDF bytes.
            guard previous.document == document else { throw ReaderStorage.Conflict.score }
            snapshot = previous.snapshot
        } else {
            snapshot = try await store.load(document)
        }
        // Single occurrences never enter the cache. Release large drawing
        // and image blobs as soon as the final occurrence has consumed them.
        let count = remaining[scoreID, default: 1] - 1
        remaining[scoreID] = count
        saved[scoreID] = count > 0 ? (document, snapshot) : nil
        return (snapshot, previous == nil)
    }
}
