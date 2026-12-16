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
        urls.compactMap { source in
            guard source.pathExtension.lowercased() == "pdf" else { return nil }
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            if source.deletingLastPathComponent().standardizedFileURL.path == documentsURL.standardizedFileURL.path {
                return source.lastPathComponent
            }
            let destination = uniqueDestination(for: source.lastPathComponent)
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
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = documentsURL.appendingPathComponent(filename)
        var counter = 2
        while names.contains(candidate.lastPathComponent) || FileManager.default.fileExists(atPath: candidate.path) {
            candidate = documentsURL.appendingPathComponent("\(base) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    // MARK: Mutations

    func markOpened(_ score: Score) throws {
        guard let id = score.id else { return }
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET lastOpenedAt = ? WHERE id = ?", arguments: [Date(), id])
        }
    }

    func saveLastPosition(_ position: LastPosition, for scoreID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET lastPage = ?, lastHalf = ? WHERE id = ?", arguments: [position.page, position.half, scoreID])
        }
    }

    func delete(_ score: Score) throws {
        try? FileManager.default.removeItem(at: documentsURL.appendingPathComponent(score.filename))
        try dbQueue.write { db in
            try DropboxDismissal.remember(score, in: db)
            _ = try score.delete(db)
        }
    }

    nonisolated func fileURL(for score: Score) -> URL {
        documentsURL.appendingPathComponent(score.filename)
    }
}

extension ScannedFile {
    init(file: DiskFile) throws {
        let sha256 = try FileHash.sha256(of: file.url)
        guard let document = PDFDocument(url: file.url) else { throw CocoaError(.fileReadCorruptFile) }
        let pageCount = document.pageCount
        let firstPageNumber = PageNumbering.offset(count: pageCount) { document.page(at: $0)?.label }
        let embeddedTitle = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = embeddedTitle.flatMap { $0.isEmpty ? nil : $0 }
            ?? (file.name as NSString).deletingPathExtension
        let author = (document.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(file: file, sha256: sha256, pageCount: pageCount, firstPageNumber: firstPageNumber,
                  title: title, composer: author.flatMap { $0.isEmpty ? nil : $0 })
    }
}
