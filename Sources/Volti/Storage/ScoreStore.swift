import Foundation
import GRDB
@preconcurrency import PDFKit

actor ScoreStore {
    nonisolated let dbQueue: DatabaseQueue
    nonisolated let documentsURL: URL

    let scanner: ScoreScanner

    init(dbQueue: DatabaseQueue, documentsURL: URL) {
        self.dbQueue = dbQueue
        self.documentsURL = documentsURL
        scanner = ScoreScanner(dbQueue: dbQueue, documentsURL: documentsURL) { try ScannedFile(file: $0) }
    }

    func rescan() async throws { try await scanner.rescan() }

    // MARK: Import

    nonisolated func copyIntoDocuments(_ urls: [URL]) -> [String] {
        var destinations = ScoreDestinations(directory: documentsURL)
        return urls.compactMap { source in
            guard source.pathExtension.lowercased() == "pdf" else { return nil }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            if ScoreDestinations.isLibraryPDF(source, in: documentsURL) {
                return source.lastPathComponent
            }
            let destination = destinations.reserve(source.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: source, to: destination)
                return destination.lastPathComponent
            } catch {
                return nil
            }
        }
    }

    func importFiles(_ urls: [URL]) async throws -> [Score] {
        let names = copyIntoDocuments(urls)
        return try await registerImported(filenames: names)
    }

    func registerImported(filenames: [String]) async throws -> [Score] {
        try await scanner.registerImported(filenames: filenames)
    }

    nonisolated func uniqueDestination(for filename: String, reserving names: Set<String> = []) -> URL {
        var destinations = ScoreDestinations(directory: documentsURL, reserving: names)
        return destinations.reserve(filename)
    }

    // MARK: Mutations

    func saveReadingState(_ update: PageSaver.Update, for document: AnnotationDocument) throws {
        try dbQueue.write { db in
            let pages = try ReaderStorage.pages(in: db, scoreID: document.scoreID,
                                                sha256: document.sha256, addedAt: document.addedAt)
            if let position = update.position {
                guard pages.contains(position.page), (0...1).contains(position.half) else {
                    throw ReaderStorage.Conflict.score
                }
            }
            try db.execute(sql: """
                UPDATE score SET lastOpenedAt = COALESCE(?, lastOpenedAt),
                    lastPage = COALESCE(?, lastPage), lastHalf = COALESCE(?, lastHalf)
                WHERE id = ?
                """, arguments: [update.openedAt, update.position?.page, update.position?.half, document.scoreID])
        }
    }

    nonisolated func fileURL(for score: Score) -> URL {
        documentsURL.appendingPathComponent(score.filename)
    }
}

/// One directory snapshot per import, including pending names not yet on disk.
/// Publication still uses non-overwriting file moves or copies.
struct ScoreDestinations {
    private let directory: URL
    private var occupied: Set<String>

    init(directory: URL, reserving names: Set<String> = []) {
        self.directory = directory
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        occupied = Set(files.map(GeneratedPDF.filenameKey))
        occupied.formUnion(names.lazy.map(GeneratedPDF.filenameKey))
    }

    /// A library PDF must be directly visible to the nonrecursive document scan.
    static func isLibraryPDF(_ source: URL, in directory: URL) -> Bool {
        source.pathExtension.lowercased() == "pdf" && source.lastPathComponent.unicodeScalars.first != "." &&
            source.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
    }

    mutating func reserve(_ filename: String, keeping current: String? = nil) -> URL {
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        // Numbered endings stay distinct even if a clipped first candidate
        // already ends in " 2". Check for new entries without following links.
        var info = stat()
        for number in 1...(occupied.count + 2) {
            let name = GeneratedPDF.filename(stem: stem, extension: ext, copyNumber: number)
            // The score may already own the first available numbered variant.
            if name == current { return directory.appendingPathComponent(name) }
            let key = GeneratedPDF.filenameKey(name)
            guard !occupied.contains(key) else { continue }
            let url = directory.appendingPathComponent(name, isDirectory: false)
            guard lstat(url.path, &info) != 0 else { continue }
            occupied.insert(key)
            return url
        }
        // The directory changed after enumeration or couldn't be enumerated.
        let fallback = GeneratedPDF.filename(stem: UUID().uuidString, extension: ext)
        occupied.insert(GeneratedPDF.filenameKey(fallback))
        return directory.appendingPathComponent(fallback, isDirectory: false)
    }
}

extension ScannedFile {
    init(file: DiskFile) throws {
        let sha256 = try FileHash.sha256(of: file.url)
        guard let document = PDFDocument(url: file.url) else { throw CocoaError(.fileReadCorruptFile) }
        let pageCount = document.pageCount
        let firstPageNumber = PageNumbering.offset(count: pageCount) { document.page(at: $0)?.label }
        self.init(file: file, sha256: sha256, pageCount: pageCount, firstPageNumber: firstPageNumber,
                  automaticFetch: UserDefaults.standard.bool(forKey: SettingsKeys.automaticFetch)) {
            PDFDocumentInfo.properties(of: document)
        }
    }
}
