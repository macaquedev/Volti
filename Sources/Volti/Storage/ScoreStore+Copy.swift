import Foundation
import GRDB

extension ScannedFile {
    /// Publish through ScoreScanner.movingFiles so even a failed destination
    /// check rolls back every move. A rename can advance ctime on the same file.
    func publish(to destination: URL, move: (URL, URL) throws -> Void) throws -> Score {
        try verifyStagedFile()
        try move(file.url, destination)
        let published = try DiskFile(url: destination)
        guard published.identity == file.identity, published.size == file.size, published.modified == file.modified
        else { throw CocoaError(.fileReadUnknown) }
        var score = Score(self)
        score.filename = published.name
        score.fileIdentity = published.identity
        score.fileChange = published.change
        return score
    }

    /// On iPad a staged file's change time can advance while we decode page
    /// drawings. Only accept that change for the same file with identical bytes.
    func verifyStagedFile() throws {
        let current = try DiskFile(url: file.url)
        guard current != file else { return }
        guard current.identity == file.identity, current.modified == file.modified, current.size == file.size,
              try FileHash.sha256(of: file.url) == sha256, try DiskFile(url: file.url) == current
        else { throw CocoaError(.fileReadUnknown) }
    }
}

struct CopySource: Sendable {
    let score: Score
    let file: DiskFile
    let pageOffset: Int

    static func requirePhysicalID(_ score: Score) throws -> Int64 {
        // Only physical entries own files. Never resolve a bookmark key as a path,
        // even if an identically named file happens to exist.
        guard let id = score.id, !score.isBookmark, !score.isDeleted, score.missingFilename == nil,
              score.filename == (score.filename as NSString).lastPathComponent else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return id
    }

    init(_ score: Score, store: ScoreStore, offset: Int) throws {
        _ = try Self.requirePhysicalID(score)
        self.score = score
        file = try DiskFile(url: store.fileURL(for: score))
        pageOffset = offset
    }

    func current(in db: Database, store: ScoreStore) throws -> Score {
        let current = try score.currentDocument(in: db)
        guard try DiskFile(url: store.fileURL(for: current)) == file else { throw CocoaError(.fileReadUnknown) }
        return current
    }
}

private struct PendingCopy: Sendable {
    enum Kind: Sendable {
        case duplicate, merge
        case rearranged(Rearrangement.Placements, activeID: Int64?)
    }

    let kind: Kind
    let sources: [CopySource]
    let filename: String
    let scan: ScannedFile

    init(staged: URL, sources: [CopySource], filename: String, title: String, pages: Int, kind: Kind) throws {
        self.kind = kind
        self.sources = sources
        self.filename = filename
        scan = try ScannedFile(file: DiskFile(url: staged), sha256: FileHash.sha256(of: staged),
                               pageCount: pages, firstPageNumber: nil, title: title, composer: nil)
    }
}

extension ScoreStore {
    func duplicate(_ scores: [Score]) async throws {
        guard !scores.isEmpty else { return }
        _ = try await publishCopies { directory in
            try scores.map { score in
                try Task.checkCancellation()
                let source = try CopySource(score, store: self, offset: 0)
                return try stageDuplicate(source, in: directory)
            }
        }
    }

    private func stageDuplicate(_ source: CopySource, in directory: URL) throws -> PendingCopy {
        let score = source.score
        let staged = directory.appendingPathComponent(UUID().uuidString)
        // Clone the exact bytes, including any legacy revision. The new row inherits its verified boundary.
        try FileManager.default.copyItem(at: source.file.url, to: staged)
        let copy = try PendingCopy(staged: staged, sources: [source], filename: score.filename,
                                   title: score.title, pages: score.pageCount, kind: .duplicate)
        try pdfSource(for: score).verify(digest: copy.scan.sha256)
        return copy
    }

    func deleteCropBackups(_ backups: [CropBackup]) async throws {
        try await dbQueue.write { db in
            for backup in backups { try backup.delete(in: db) }
        }
    }

    func restoreCropBackup(_ backup: CropBackup, keepBoth: Bool) async throws {
        let score = try await dbQueue.read { db in
            try Score.available.filter(Column("id") == backup.scoreID).fetchOne(db)
        }
        guard let score, score.sha256 == backup.sha256 else { throw ReaderStorage.Conflict.score }
        let source = try CopySource(score, store: self, offset: 0)
        let directory = keepBoth ? try stagingFolder() : nil
        defer { if let directory { try? FileManager.default.removeItem(at: directory) } }
        let copies: [PendingCopy]
        if let directory {
            copies = [try stageDuplicate(source, in: directory)]
        } else {
            try verifyBytes(of: score, file: source.file)
            copies = []
        }
        _ = try await scanner.publish(copies, into: self, restoring: (backup, source))
    }

    private func copyTitle(_ title: String) throws -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".pdf") { name.removeLast(4) }
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("\u{0}") else { throw CocoaError(.fileWriteInvalidFileName) }
        return name
    }

    private func stage(_ data: Data, named title: String, pages: Int, sources: [CopySource],
                       kind: PendingCopy.Kind, in directory: URL) throws -> PendingCopy {
        let filename = title.replacingOccurrences(of: "/", with: "-") + ".pdf"
        let staged = directory.appendingPathComponent(UUID().uuidString)
        try data.write(to: staged, options: .withoutOverwriting)
        return try PendingCopy(staged: staged, sources: sources, filename: filename, title: title, pages: pages, kind: kind)
    }

    func rearrange(_ original: Score, sections: [[RearrangementPage]], named title: String, activeID: Int64?) async throws -> [Score] {
        let name = try copyTitle(title)
        guard !sections.isEmpty else { throw PDFError("Select at least one page.") }
        return try await publishCopies { directory in
            var draft = try Rearrangement(original, in: self)
            return try sections.enumerated().map { index, pages in
                try Task.checkCancellation()
                let part = try draft.section(pages)
                let label = sections.count == 1 ? name : "\(name)-\(index + 1)"
                return try stage(part.data, named: label, pages: pages.count, sources: part.sources,
                                 kind: .rearranged(part.placements, activeID: activeID), in: directory)
            }
        }
    }

    @discardableResult
    func merge(_ scores: [Score], title: String) async throws -> Score {
        guard scores.count > 1 else { throw CocoaError(.fileWriteInvalidFileName) }
        let name = try copyTitle(title)
        var output = PDFPageAssembly()
        var sources: [CopySource] = []
        for score in scores {
            try Task.checkCancellation()
            let source = try CopySource(score, store: self, offset: output.pageCount)
            let file = try PDFFile(bytes: [UInt8](pdfSource(for: score).data()))
            try output.append(file: file)
            sources.append(source)
        }
        let published = try await publishCopies { directory in
            [try stage(output.document(), named: name, pages: output.pageCount, sources: sources,
                       kind: .merge, in: directory)]
        }
        return published[0]
    }

    private func publishCopies(_ prepare: (URL) throws -> [PendingCopy]) async throws -> [Score] {
        let directory = try stagingFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let copies = try prepare(directory)
        return try await scanner.publish(copies, into: self)
    }

    func stagingFolder() throws -> URL {
        let url = documentsURL.appendingPathComponent(".copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
}

private extension ScoreScanner {
    // Serialize file publication and rollback with directory enumeration. A scan already
    // inspecting older results retries when it observes the changed set of score IDs.
    func publish(_ copies: [PendingCopy], into store: ScoreStore,
                 restoring: (CropBackup, CopySource)? = nil) throws -> [Score] {
        try movingFiles(in: store) { db, move in
            var destinations = try ScoreDestinations(directory: store.documentsURL, reserving: Score.reservedFilenames(in: db))
            var created: [Score] = []
            for copy in copies {
                try Task.checkCancellation()
                let sources = try copy.sources.map { try $0.current(in: db, store: store) }
                let destination = destinations.reserve(copy.filename)
                var score = try copy.scan.publish(to: destination, move: move)
                switch copy.kind {
                case .merge:
                    break
                case .rearranged(_, let activeID):
                    do { try CollectionsStore.requireActiveLibrary(activeID, in: db) }
                    catch CollectionsStore.ItemError.stale { throw PDFError("The selected library changed. Reopen Rearrange and try again.") }
                    guard let source = sources.first else { throw AnnotationStore.CommitError.invalid }
                    score.copyMetadata(from: source)
                    score.title = copy.scan.title
                case .duplicate:
                    guard let source = sources.first else { throw AnnotationStore.CommitError.invalid }
                    score.copyMetadata(from: source)
                    score.coverPage = source.coverPage
                    score.marginZoom = source.marginZoom
                    score.audioData = source.audioData
                    score.pitchSetting = source.pitchSetting
                    score.midiProgram = source.midiProgram
                    score.midiChannel = source.midiChannel
                    score.midiData = source.midiData
                    score.legacyPDFLength = source.legacyPDFLength
                }
                try score.insert(db)
                guard let id = score.id else { throw AnnotationStore.CommitError.invalid }
                var bookmarkNames = Set<String>()
                for (index, source) in copy.sources.enumerated() {
                    guard let sourceID = source.score.id else { throw AnnotationStore.CommitError.invalid }
                    let destinations: PageDestinations
                    switch copy.kind {
                    case .duplicate:
                        // An exact clone retains the entire editable sidecar, even for a shorter revision.
                        destinations = try PageDestinations()
                    case .rearranged(let mapping, _):
                        guard let pages = mapping[sourceID] else { continue }
                        destinations = try PageDestinations(pages: pages)
                        try CollectionsStore.copyRearrangedBookmarks(from: sourceID, to: id, destinations: destinations,
                                                                     names: &bookmarkNames, in: db)
                    case .merge:
                        // Use the number of pages actually appended, even when
                        // the library's recorded page count is stale.
                        let end = index + 1 < copy.sources.count ? copy.sources[index + 1].pageOffset : score.pageCount
                        destinations = try PageDestinations(offset: source.pageOffset, end: end)
                    }
                    try AnnotationRecords.copy(from: sourceID, to: id, destinations: destinations, in: db)
                    try ScoreNote.copy(from: source.score, to: score, destinations: destinations, in: db)
                }
                created.append(score)
            }
            if let (backup, source) = restoring {
                try Task.checkCancellation()
                let score = try source.current(in: db, store: store)
                try backup.restore(in: db, pageCount: score.pageCount, copyID: created.first?.id)
            }
            return created
        }
    }
}
