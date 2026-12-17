import Foundation
import GRDB

extension PDFExportItem {
    /// Check all selected revisions together. A physical score can have the
    /// same filename and digest but a different legacy annotation boundary.
    static func validateDocuments(_ items: [Self], in db: Database) throws {
        for case let .score(score, _) in items {
            try Task.checkCancellation()
            guard score.id != nil, !score.isDeleted else { throw PDFError("The score is no longer in the library.") }
            _ = try score.currentDocument(in: db)
        }
    }

    /// Unmarked archives bypass the writer and standalone PDF reopen check.
    /// Only a truncated revision needs inspection. Keep whole originals opaque.
    static func validateLegacyArchive(_ data: Data, for score: Score) throws {
        guard score.legacyPDFLength != nil else { return }
        guard try PDFFile(bytes: Array(data)).pages().count == score.pageCount else {
            throw PDFError("The page count changed. Reopen the score.")
        }
    }
}
