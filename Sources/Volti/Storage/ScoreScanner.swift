import Foundation
import GRDB

struct DiskFile: Hashable, Sendable {
    let url: URL
    let size: Int64
    let modified: Date
    let identity: String
    let change: String
    var name: String { url.lastPathComponent }

    /// Renaming a file can advance its change time, but not its modification time.
    func matchesAfterMove(_ original: DiskFile) -> Bool {
        identity == original.identity && size == original.size && modified == original.modified
    }

    init(url: URL) throws {
        // One metadata read. A replacement can preserve both size and mtime.
        // Reject symlinks, whose targets can change outside the library.
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw CocoaError(.fileReadUnknown)
        }
        self.url = url
        size = Int64(info.st_size)
        let node = "\(info.st_dev):\(info.st_ino)"
        #if canImport(Darwin)
        let birth = info.st_birthtimespec
        identity = "\(node):\(birth.tv_sec):\(birth.tv_nsec)"
        let (mtime, ctime) = (info.st_mtimespec, info.st_ctimespec)
        #else
        // Linux host checks lack the APFS birth timestamp.
        identity = node
        let (mtime, ctime) = (info.st_mtim, info.st_ctim)
        #endif
        modified = Date(timeIntervalSince1970: Double(mtime.tv_sec) + Double(mtime.tv_nsec) / 1e9)
        change = "\(ctime.tv_sec):\(ctime.tv_nsec)"
    }
}

struct ScannedFile: Sendable {
    let file: DiskFile
    let sha256: String
    let pageCount: Int
    let firstPageNumber: Int?
    let title: String
    let composer: String?
    typealias PDFProperties = (title: String?, author: String?, subject: String?, keywords: String?)
    var initialProperties: PDFProperties?
}

extension ScannedFile {
    /// The file stem wins over the PDF title, even with automatic fetching on.
    init(file: DiskFile, sha256: String, pageCount: Int, firstPageNumber: Int?,
         automaticFetch: Bool, properties: () -> PDFProperties) {
        self.init(file: file, sha256: sha256, pageCount: pageCount, firstPageNumber: firstPageNumber,
                  title: (file.name as NSString).deletingPathExtension, composer: nil)
        if automaticFetch { initialProperties = properties() }
    }
}

extension Score {
    init(_ scan: ScannedFile) {
        self.init(
            id: nil, filename: scan.file.name, title: scan.title, composer: scan.composer,
            pageCount: scan.pageCount, addedAt: Date(), lastOpenedAt: nil, lastPage: 0,
            sha256: scan.sha256, fileSize: scan.file.size, modifiedAt: scan.file.modified,
            firstPageNumber: scan.firstPageNumber, fileIdentity: scan.file.identity, fileChange: scan.file.change)
    }

    mutating func apply(_ scan: ScannedFile) {
        pageCount = scan.pageCount
        if sha256 != scan.sha256 { legacyPDFLength = nil }
        sha256 = scan.sha256
        fileSize = scan.file.size
        modifiedAt = scan.file.modified
        fileIdentity = scan.file.identity
        fileChange = scan.file.change
        lastPage = min(lastPage, max(0, scan.pageCount - 1))
    }
}

/// Only the inspector needs PDFKit. The directory and database reconciliation
/// are identical for host checks and the iPad.
actor ScoreScanner {
    private let dbQueue: DatabaseQueue
    private let documentsURL: URL
    private let inspect: @Sendable (DiskFile) async throws -> ScannedFile
    private var active: Task<Void, Error>?
    private var requested = false

    init(dbQueue: DatabaseQueue, documentsURL: URL, inspect: @escaping @Sendable (DiskFile) async throws -> ScannedFile) {
        self.dbQueue = dbQueue
        self.documentsURL = documentsURL
        self.inspect = inspect
    }

    func rescan() async throws {
        // Imports arriving after enumeration need another pass before any waiter returns.
        requested = true
        if let active { return try await active.value }
        let task = Task {
            defer { active = nil }
            while requested {
                requested = false
                try await scan()
            }
        }
        active = task
        try await task.value
    }

    func registerImported(filenames: [String]) async throws -> [Score] {
        try await rescan()
        return try await dbQueue.read { db in
            let rows = try Score.available.filter(filenames.contains(Column("filename"))).fetchAll(db)
            let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.filename, $0) })
            return try filenames.map { name in
                guard let score = byName[name] else { throw CocoaError(.fileReadNoSuchFile) }
                return score
            }
        }
    }

    private static func records(_ db: Database) throws -> [Score] {
        try Score.filter(Column("deletedAt") == nil && Column("bookmarkID") == nil)
            .order(Column("id")).fetchAll(db)
    }

    private func scan() async throws {
        let known = try await dbQueue.read { try Self.records($0) }
        let available = known.filter { $0.missingFilename == nil }
        let contested = Set(known.compactMap(\.missingFilename))
        let byName = Dictionary(uniqueKeysWithValues: available.map { ($0.filename, $0) })
        let files = try FileManager.default.contentsOfDirectory(
            at: documentsURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        var unchanged = Set<String>()
        var pending: [DiskFile] = []
        for url in files where url.pathExtension.lowercased() == "pdf" {
            guard let file = try? DiskFile(url: url) else { continue }
            if !contested.contains(file.name), let score = byName[file.name], score.fileSize == file.size,
               score.fileIdentity == file.identity, score.fileChange == file.change {
                unchanged.insert(file.name)
            } else {
                pending.append(file)
            }
        }
        guard !pending.isEmpty || unchanged.count != available.count else { return }

        // Finish every batch before matching hashes. A later batch might contain
        // an identical clone or the original name of an earlier candidate.
        var scanned: [ScannedFile] = []
        let width = 4
        for start in stride(from: 0, to: pending.count, by: width) {
            if requested { return }
            let batch = pending[start..<min(start + width, pending.count)]
            await withTaskGroup(of: ScannedFile?.self) { group in
                for file in batch { group.addTask { [inspect] in try? await inspect(file) } }
                for await result in group {
                    if let result { scanned.append(result) }
                }
            }
        }
        if requested { return }
        let changes = scanned.sorted { $0.file.name < $1.file.name }
        let stable = unchanged
        let applied = try await dbQueue.write { db in
            let current = try Self.records(db)
            // Do not undo a trash move, restore, or rename made during inspection.
            guard current.count == known.count, zip(current, known).allSatisfy({ a, b in
                a.id == b.id && a.filename == b.filename && a.missingFilename == b.missingFilename
                    && a.sha256 == b.sha256 && a.fileIdentity == b.fileIdentity && a.fileChange == b.fileChange
            }), changes.allSatisfy({ (try? DiskFile(url: $0.file.url)) == $0.file }) else { return false }
            try Self.apply(changes, unchanged: stable, to: current, db: db)
            return true
        }
        if !applied { requested = true }
    }

    private static func apply(_ scans: [ScannedFile], unchanged: Set<String>, to rows: [Score], db: Database) throws {
        let byHash = Dictionary(grouping: rows, by: \.sha256)
        let incoming = Dictionary(grouping: scans, by: \.sha256)
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.filename, $0) })
        var matches: [String: Score] = [:]
        var assigned = Set<Int64>()
        for scan in scans {
            let name = scan.file.name
            let candidates = byHash[scan.sha256] ?? []
            let same = candidates.filter { ($0.missingFilename ?? $0.filename) == name }
            let match: Score?
            if same.count == 1 {
                match = same.first
            } else if candidates.count == 1, incoming[scan.sha256]?.count == 1,
                      let only = candidates.first, !unchanged.contains(only.filename), byName[name] == nil {
                match = only
            } else {
                match = nil
            }
            if let match, let id = match.id {
                matches[name] = match
                assigned.insert(id)
            }
        }
        // A reused path alone cannot authorize transferring the original's
        // annotations. Keep edits only when the same live file was updated.
        for scan in scans where matches[scan.file.name] == nil {
            if let live = byName[scan.file.name], live.missingFilename == nil,
               live.fileIdentity == scan.file.identity, let id = live.id, !assigned.contains(id) {
                matches[scan.file.name] = live
            }
        }

        // Free unique filenames before moving or inserting rows. The reserved
        // path exists only in SQLite, never on disk or in Recently Deleted.
        for row in rows where row.missingFilename == nil && !unchanged.contains(row.filename) {
            guard let id = row.id, matches[row.filename]?.id != id else { continue }
            var hidden = row
            hidden.missingFilename = row.filename
            hidden.filename = ".Missing/\(id)"
            try hidden.updateChanges(db, from: row)
        }

        for scan in scans {
            if let old = matches[scan.file.name] {
                var restored = old
                restored.filename = scan.file.name
                restored.missingFilename = nil
                restored.apply(scan)
                if old.filename == restored.filename {
                    try restored.updateChanges(db, from: old)
                } else {
                    // A renamed row may have been parked while freeing its old name.
                    try restored.update(db)
                }
            } else {
                var score = Score(scan)
                // Only this path creates a new library score from a scanned PDF.
                // Existing rows and imported archives own their metadata.
                if let fields = scan.initialProperties {
                    score.composer = fields.author
                    score.genres = fields.subject
                    score.tags = fields.keywords
                }
                try score.insert(db)
            }
        }
    }
}
