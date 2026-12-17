import Foundation

extension Score {
    /// A Page covers only its start. An Item's stored end is inclusive.
    var hasValidBookmarkSpan: Bool {
        guard let bookmarkStart else { return false }
        return documentRange.last == (bookmarkEnd ?? bookmarkStart)
    }
}

extension ScoreStore {
    nonisolated func pdfSource(for score: Score) -> PDFSource {
        source(for: score, scoped: true)
    }

    /// The reader and absolute-page exporter address the original document.
    /// Other consumers, especially drag providers, must use pdfSource(for:).
    nonisolated func documentSource(for score: Score) -> PDFSource {
        source(for: score, scoped: false)
    }

    private nonisolated func source(for score: Score, scoped: Bool) -> PDFSource {
        guard score.isBookmark else {
            return PDFSource(url: fileURL(for: score), legacyLength: score.legacyPDFLength, sha256: score.sha256)
        }
        guard let parent = score.parentFilename, score.parentScoreID != nil, score.parentAddedAt != nil,
              !parent.hasPrefix("."), !parent.contains("/"), !parent.contains("\0"),
              parent.lowercased().hasSuffix(".pdf"), score.hasValidBookmarkSpan else {
            // A malformed bookmark must never degrade into an unscoped read.
            return PDFSource(url: documentsURL, legacyLength: nil, sha256: score.sha256, pages: 0..<0)
        }
        return PDFSource(url: documentsURL.appendingPathComponent(parent), legacyLength: score.legacyPDFLength,
                         sha256: score.sha256, pages: scoped ? score.documentRange : nil)
    }
}

/// The same immutable page content backs the reader, thumbnails and exported copies.
/// A PDF imported from another library may itself contain Volti annotations.
struct PDFSource: Sendable, Codable, Hashable {
    let url: URL
    let legacyLength: Int64?
    let sha256: String

    /// Absolute physical pages, retained across local drag encoding.
    let pages: Range<Int>?

    init(url: URL, legacyLength: Int64?, sha256: String, pages: Range<Int>? = nil) {
        self.url = url
        self.legacyLength = legacyLength
        self.sha256 = sha256
        self.pages = pages
    }

    func data() throws -> Data {
        if let pages, pages.isEmpty || pages.lowerBound < 0 { throw CocoaError(.fileReadCorruptFile) }
        // File names can be reused between a scan and a share. Verify the
        // snapshot we will actually send, without a mutable file mapping.
        let data = try Data(contentsOf: url, options: .uncached)
        try verify(digest: FileHash.sha256(of: data))
        let original: Data
        if let length = legacyLength {
            guard length > 0, length < data.count else { throw CocoaError(.fileReadCorruptFile) }
            original = data.prefix(Int(length))
        } else {
            original = data
        }
        guard let pages else { return original }
        var assembly = PDFPageAssembly()
        try assembly.append(file: PDFFile(bytes: [UInt8](original)), pages: pages)
        return try assembly.document(includeSourceInfo: false)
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
        guard legacyLength != nil || pages != nil else { return { PDFDocument(url: url) } }
        let bytes = try data()
        return { PDFDocument(data: bytes) }
    }
}
#endif
