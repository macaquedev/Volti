import Foundation
import GRDB
@preconcurrency import PDFKit

actor ScoreStore {
    nonisolated let dbQueue: DatabaseQueue
    nonisolated let documentsURL: URL
    nonisolated let pdfSync: PDFAnnotationSync

    init(dbQueue: DatabaseQueue, documentsURL: URL) {
        self.dbQueue = dbQueue
        self.documentsURL = documentsURL
        pdfSync = PDFAnnotationSync(dbQueue: dbQueue, documentsURL: documentsURL)
    }

    // MARK: Scanning

    private var activeRescan: Task<Void, Error>?

    func rescan() async throws {
        if let activeRescan { return try await activeRescan.value }
        let task = Task { try await performRescan() }
        activeRescan = task
        defer { activeRescan = nil }
        try await task.value
    }

    private func performRescan() async throws {
        let onDisk = try pdfFilesOnDisk()
        let known = try await dbQueue.read { try Score.filter(Column("deletedAt") == nil).fetchAll($0) }
        let knownByName = Dictionary(known.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let diskNames = Set(onDisk.map(\.name))
        var orphans = known.filter { !diskNames.contains($0.filename) }

        let changed = onDisk.filter { file in
            guard let existing = knownByName[file.name] else { return true }
            return existing.fileSize != file.size || abs(existing.modifiedAt.timeIntervalSince(file.modified)) > 0.01
        }

        for batch in changed.chunked(into: Self.scanBatchSize) {
            let scanned = await Self.scan(batch)
            let current = orphans
            orphans = try await dbQueue.write { db in
                var remaining = current
                for scan in scanned {
                    if var existing = knownByName[scan.file.name] {
                        existing.apply(scan)
                        try existing.update(db)
                    } else if let index = remaining.firstIndex(where: { $0.sha256 == scan.sha256 }) {
                        var renamed = remaining.remove(at: index)
                        renamed.filename = scan.file.name
                        renamed.apply(scan)
                        try renamed.update(db)
                    } else {
                        var score = Score(scan)
                        try score.insert(db)
                    }
                }
                return remaining
            }
        }
        let rewritten = changed.compactMap { knownByName[$0.name]?.id }
        if !rewritten.isEmpty {
            let sync = pdfSync
            Task { await sync.filesChanged(rewritten) }
        }
        let stale = orphans
        if !stale.isEmpty {
            try await dbQueue.write { db in
                for orphan in stale {
                    try DropboxDismissal.remember(orphan, in: db)
                    try orphan.delete(db)
                }
            }
        }
    }

    private static let scanBatchSize = 12
    private static let scanConcurrency = 4

    private static func scan(_ files: [DiskFile]) async -> [ScannedFile] {
        await withTaskGroup(of: ScannedFile?.self) { group in
            var iterator = files.makeIterator()
            var results: [ScannedFile] = []
            func addNext() {
                guard let file = iterator.next() else { return }
                group.addTask { try? ScannedFile(file: file) }
            }
            for _ in 0..<scanConcurrency { addNext() }
            while let scanned = await group.next() {
                if let scanned { results.append(scanned) }
                addNext()
            }
            return results
        }
    }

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
        try await rescan()
        return try await dbQueue.read { db in
            try Score.filter(filenames.contains(Column("filename"))).fetchAll(db)
        }
    }

    nonisolated func uniqueDestination(for filename: String) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var candidate = documentsURL.appendingPathComponent(filename)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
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

    // MARK: Disk

    private func pdfFilesOnDisk() throws -> [DiskFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: documentsURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        return urls.compactMap { url in
            guard url.pathExtension.lowercased() == "pdf",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  let size = values.fileSize,
                  let modified = values.contentModificationDate else { return nil }
            return DiskFile(url: url, size: Int64(size), modified: modified)
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

struct DiskFile: Sendable {
    let url: URL
    let size: Int64
    let modified: Date
    var name: String { url.lastPathComponent }
}

struct ScannedFile: Sendable {
    let file: DiskFile
    let sha256: String
    let pageCount: Int
    let firstPageNumber: Int?
    let title: String
    let composer: String?

    init(file: DiskFile) throws {
        self.file = file
        sha256 = try FileHash.sha256(of: file.url)
        let document = PDFDocument(url: file.url)
        pageCount = document?.pageCount ?? 0
        firstPageNumber = PageNumbering.offset(count: pageCount) { document?.page(at: $0)?.label }
        let embeddedTitle = (document?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        title = embeddedTitle.flatMap { $0.isEmpty ? nil : $0 }
            ?? (file.name as NSString).deletingPathExtension
        let author = (document?.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        composer = author.flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension Score {
    init(_ scan: ScannedFile) {
        self.init(
            id: nil, filename: scan.file.name, title: scan.title, composer: scan.composer,
            pageCount: scan.pageCount, addedAt: Date(), lastOpenedAt: nil, lastPage: 0,
            sha256: scan.sha256, fileSize: scan.file.size, modifiedAt: scan.file.modified,
            firstPageNumber: scan.firstPageNumber)
    }

    mutating func apply(_ scan: ScannedFile) {
        pageCount = scan.pageCount
        sha256 = scan.sha256
        fileSize = scan.file.size
        modifiedAt = scan.file.modified
        lastPage = min(lastPage, max(0, scan.pageCount - 1))
    }
}
