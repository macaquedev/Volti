import Foundation
import GRDB

struct CopySource: Sendable {
    let score: Score
    let file: DiskFile
    let pageOffset: Int

    init(_ score: Score, store: ScoreStore, offset: Int) throws {
        guard score.id != nil, !score.isDeleted, score.missingFilename == nil else { throw CocoaError(.fileReadNoSuchFile) }
        self.score = score
        file = try DiskFile(url: store.fileURL(for: score))
        pageOffset = offset
    }

    func current(in db: Database, store: ScoreStore) throws -> Score {
        guard let id = score.id, let current = try Score.available.filter(Column("id") == id).fetchOne(db),
              current.filename == score.filename, current.sha256 == score.sha256,
              current.legacyPDFLength == score.legacyPDFLength,
              try DiskFile(url: store.fileURL(for: current)) == file else { throw CocoaError(.fileReadUnknown) }
        return current
    }
}

private struct PendingCopy: Sendable {
    let sources: [CopySource]
    let filename: String
    let scan: ScannedFile

    init(staged: URL, sources: [CopySource], filename: String, title: String, pages: Int) throws {
        self.sources = sources
        self.filename = filename
        scan = try ScannedFile(file: DiskFile(url: staged), sha256: FileHash.sha256(of: staged),
                               pageCount: pages, firstPageNumber: nil, title: title, composer: nil)
    }
}

extension ScoreStore {
    func duplicate(_ scores: [Score]) async throws {
        guard !scores.isEmpty else { return }
        let directory = try stagingFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let copies = try scores.map { score in
            try Task.checkCancellation()
            let source = try CopySource(score, store: self, offset: 0)
            let staged = directory.appendingPathComponent(UUID().uuidString)
            // Clone the exact bytes, including any legacy revision. The new row inherits its verified boundary.
            try FileManager.default.copyItem(at: source.file.url, to: staged)
            let copy = try PendingCopy(staged: staged, sources: [source], filename: score.filename,
                                       title: score.title, pages: score.pageCount)
            try pdfSource(for: score).verify(digest: copy.scan.sha256)
            return copy
        }
        _ = try await scanner.publish(copies, into: self)
    }

    @discardableResult
    func merge(_ scores: [Score], title: String) async throws -> Score {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".pdf") { name.removeLast(4) }
        guard scores.count > 1, !name.isEmpty, !name.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
        let filename = name.replacingOccurrences(of: "/", with: "-") + ".pdf"
        var output = PDFPageAssembly()
        var sources: [CopySource] = []
        for score in scores {
            try Task.checkCancellation()
            let source = try CopySource(score, store: self, offset: output.pageCount)
            let file = try PDFFile(bytes: [UInt8](pdfSource(for: score).data()))
            try output.append(file: file)
            sources.append(source)
        }
        let directory = try stagingFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staged = directory.appendingPathComponent("merge.pdf")
        try output.document().write(to: staged, options: .withoutOverwriting)
        let copy = try PendingCopy(staged: staged, sources: sources, filename: filename, title: name, pages: output.pageCount)
        return try await scanner.publish([copy], into: self)[0]
    }

    private func stagingFolder() throws -> URL {
        let url = documentsURL.appendingPathComponent(".copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

private extension ScoreScanner {
    // Serialize file publication and rollback with directory enumeration. A scan already
    // inspecting older results retries when it observes the changed set of score IDs.
    func publish(_ copies: [PendingCopy], into store: ScoreStore) throws -> [Score] {
        var published: [URL] = []
        do {
            return try store.dbQueue.write { db in
                var reserved = Set(try String.fetchAll(db, sql: """
                    SELECT COALESCE(missingFilename, filename) FROM score WHERE deletedAt IS NULL
                    """))
                var created: [Score] = []
                for copy in copies {
                    try Task.checkCancellation()
                    let sources = try copy.sources.map { try $0.current(in: db, store: store) }
                    let destination = store.uniqueDestination(for: copy.filename, reserving: reserved)
                    var score = Score(copy.scan)
                    score.filename = destination.lastPathComponent
                    reserved.insert(score.filename)
                    if sources.count == 1, let source = sources.first {
                        score.copyMetadata(from: source)
                        score.coverPage = source.coverPage
                        score.marginZoom = source.marginZoom
                        score.audioFilename = source.audioFilename
                        score.midiProgram = source.midiProgram
                        score.midiChannel = source.midiChannel
                        score.legacyPDFLength = source.legacyPDFLength
                    }
                    try score.insert(db)
                    guard let id = score.id else { throw AnnotationStore.CommitError.invalid }
                    for source in copy.sources {
                        guard let sourceID = source.score.id else { throw AnnotationStore.CommitError.invalid }
                        try AnnotationRecords.copy(from: sourceID, to: id, pageOffset: source.pageOffset, in: db)
                    }
                    created.append(score)
                }
                for (copy, score) in zip(copies, created) {
                    let destination = store.fileURL(for: score)
                    try FileManager.default.moveItem(at: copy.scan.file.url, to: destination)
                    published.append(destination)
                }
                return created
            }
        } catch {
            for url in published { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
}
