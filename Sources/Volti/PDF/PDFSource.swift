import Foundation

extension ScoreStore {
    nonisolated func pdfSource(for score: Score) -> PDFSource {
        PDFSource(url: fileURL(for: score), legacyLength: score.legacyPDFLength, sha256: score.sha256)
    }
}

/// The same immutable page content backs the reader, thumbnails and exported copies.
/// A PDF imported from another library may itself contain Volti annotations.
struct PDFSource: Sendable, Codable, Equatable {
    let url: URL
    let legacyLength: Int64?
    let sha256: String

    func data() throws -> Data {
        // File names can be reused between a scan and a share. Verify the
        // snapshot we will actually send, without a mutable file mapping.
        let data = try Data(contentsOf: url, options: .uncached)
        try verify(digest: FileHash.sha256(of: data))
        guard let length = legacyLength else { return data }
        guard length > 0, length < data.count else { throw CocoaError(.fileReadCorruptFile) }
        return data.prefix(Int(length))
    }

    /// Clones verify the staged file with a streaming hash. Exports and
    /// uploads verify the exact bytes in memory before selecting a revision.
    func verify(digest: String) throws {
        guard digest == sha256 else {
            throw CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "The score changed on disk. Rescan the library and try again."
            ])
        }
    }
}

#if canImport(PDFKit)
@preconcurrency import PDFKit

extension PDFSource {
    func document() throws -> PDFDocument? {
        let open = try opener()
        return open()
    }

    /// Each rendering lane needs a separate document. Check a legacy file only once.
    func opener() throws -> () -> PDFDocument? {
        guard legacyLength != nil else { return { PDFDocument(url: url) } }
        let bytes = try data()
        return { PDFDocument(data: bytes) }
    }
}
#endif
