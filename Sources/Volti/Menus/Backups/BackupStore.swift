import Foundation
import GRDB
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct BackupFile: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    let createdAt: Date

    fileprivate let generation: String

    var id: Self { self }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

/// Library backups are full copies of the metadata database (scores, setlists, bookmarks, flags).
struct BackupStore: Sendable {
    static let shared = BackupStore(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Backups", isDirectory: true))
    static let automaticName = "Automatic Backup"
    static let previousAutomaticName = "Automatic Backup (previous)"
    static let fileExtension = "voltibackup"
    private static let automaticInterval: TimeInterval = 24 * 60 * 60

    let directory: URL

    func list() -> [BackupFile] {
        guard let folder = try? BackupDirectory(directory) else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == Self.fileExtension }
            .compactMap { try? folder.file($0) }
            .sorted { lhs, rhs in
                if lhs.name.hasPrefix(Self.automaticName) != rhs.name.hasPrefix(Self.automaticName) {
                    return lhs.name.hasPrefix(Self.automaticName)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
            }
    }

    func url(named name: String) -> URL {
        directory.appendingPathComponent(name).appendingPathExtension(Self.fileExtension)
    }

    private static let publication = NSLock()

    private func manualName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              ![Self.automaticName, Self.previousAutomaticName].contains(where: {
                  name.caseInsensitiveCompare($0) == .orderedSame
              })
        else { throw CocoaError(.fileWriteInvalidFileName) }
        return name
    }

    @discardableResult
    @concurrent
    func create(named name: String, from source: DatabaseQueue) async throws -> URL {
        let base = try manualName(name)
        let folder = try BackupDirectory(directory, create: true)
        return try snapshot(from: source) { staged in
            try Self.publication.withLock {
                var index = 1
                while true {
                    let file = url(named: index == 1 ? base : "\(base) \(index)")
                    if try folder.link(staged.path, as: file.lastPathComponent) { return file }
                    index += 1
                }
            }
        }
    }

    func createManual(from source: DatabaseQueue) async throws {
        let stamp = Date().formatted(.dateTime.year().month(.abbreviated).day().hour().minute())
        try await create(named: "Backup \(stamp)".replacingOccurrences(of: ":", with: "."), from: source)
    }

    @concurrent
    func makeAutomaticBackupIfDue(from source: DatabaseQueue, now: Date = Date()) async {
        do {
            let folder = try BackupDirectory(directory, create: true)
            let current = url(named: Self.automaticName).lastPathComponent
            let previous = url(named: Self.previousAutomaticName).lastPathComponent
            func due() throws -> Bool {
                guard let date = try folder.file(url(named: Self.automaticName))?.createdAt else { return true }
                return now.timeIntervalSince(date) >= Self.automaticInterval
            }
            guard try due() else { return }
            try snapshot(from: source) { staged in
                try Self.publication.withLock {
                    guard try due() else { return }
                    guard try folder.file(url(named: Self.automaticName))?.createdAt != nil else {
                        try folder.install(staged.path, as: current)
                        return
                    }
                    try rotate(staged, in: folder, current: current, previous: previous)
                }
            }
        } catch {
            DebugLog.write("automatic backup failed: \(error.localizedDescription)")
        }
    }

    private func rotate(_ staged: URL, in folder: BackupDirectory, current: String, previous: String) throws {
        _ = try folder.file(url(named: Self.previousAutomaticName)) // Refuse a directory or symlink in either slot.
        // Keep the outgoing snapshot under a recovery name until both
        // replacements finish. A crash between them leaves that copy visible.
        let recovery = url(named: "Before Rotation \(UUID().uuidString)")
        let saved = recovery.lastPathComponent
        try folder.install(current, from: folder.fd, as: saved)
        do {
            // A damaged current backup must never displace a good previous one.
            let old = try Self.openReadOnly(recovery)
            try Self.validate(old)
            try old.close()
            try folder.replace(current, with: staged.path)
        } catch {
            try? folder.remove(saved)
            throw error
        }
        do {
            try folder.replace(previous, with: saved, from: folder.fd)
        } catch {
            try folder.replace(current, with: saved, from: folder.fd)
            throw error
        }
    }

    private func workDirectory() throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: false)
        return work
    }

    private func snapshot<T>(from source: DatabaseQueue, publish: (URL) throws -> T) throws -> T {
        try Task.checkCancellation()
        let work = try workDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let staged = work.appendingPathComponent("backup.sqlite")
        try source.read { try Self.save($0, at: staged) }
        try Task.checkCancellation()
        return try publish(staged)
    }

    private static func save(_ source: Database, at path: URL) throws {
        let target = try DatabaseQueue(path: path.path)
        try target.writeWithoutTransaction { try source.backup(to: $0) }
        try validate(target)
        try target.close()
    }

    private func pin(_ backup: BackupFile, in work: URL) throws -> URL {
        let pinned = work.appendingPathComponent("selected.sqlite")
        try Self.publication.withLock {
            let folder = try BackupDirectory(directory)
            try validate(backup, in: folder)
            // Rotation or a simultaneous rename must not redirect the subsequent read.
            let destination = try BackupDirectory(work)
            try destination.install(backup.url.lastPathComponent, from: folder.fd, as: pinned.lastPathComponent)
            guard try destination.file(pinned)?.generation == backup.generation else {
                throw CocoaError(.fileReadUnknown)
            }
        }
        return pinned
    }

    /// The transfer provider can be asked for data long after the row was selected.
    /// Only vend bytes from that generation, never a URL to a rotating backup slot.
    @concurrent
    func transferData(for backup: BackupFile) async throws -> Data {
        try Task.checkCancellation()
        let work = try workDirectory()
        defer { try? FileManager.default.removeItem(at: work) }
        let pinned = try pin(backup, in: work)
        return try Data(contentsOf: pinned, options: .mappedIfSafe)
    }

    /// Reconcile against the PDFs on this device before replacing any live data.
    /// Returns the separate recovery backup of the library immediately before publication.
    @discardableResult
    @concurrent
    func restore(_ backup: BackupFile, into store: ScoreStore) async throws -> URL {
        try Task.checkCancellation()
        let work = try workDirectory()
        defer { try? FileManager.default.removeItem(at: work) }

        let stage = try DatabaseQueue(path: work.appendingPathComponent("restore.sqlite").path)
        defer { try? stage.close() }
        let pinned = try pin(backup, in: work)
        try prepare(pinned, in: stage)
        guard try store.documentsURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        var trash = try await store.dbQueue.read { try TrashSnapshot($0, store: store) }
        try trash.reconcile(in: stage)
        let stagedStore = ScoreStore(dbQueue: stage, documentsURL: store.documentsURL)
        try await stagedStore.rescan()
        try trash.verifyMatches(in: stage)
        try Task.checkCancellation()
        return try publish(stage, into: store.dbQueue, work: work, trash: trash)
    }

    private func validate(_ backup: BackupFile, in folder: BackupDirectory) throws {
        guard backup.url == url(named: backup.name), try folder.file(backup.url) == backup else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "This backup changed or was removed. Select it again."
            ])
        }
    }

    private func prepare(_ pinned: URL, in stage: DatabaseQueue) throws {
        let source = try Self.openReadOnly(pinned)
        try source.backup(to: stage)
        try source.close()

        try Self.validate(stage)
        try AppDatabase.migrator.migrate(stage)
        // A familiar filename, timestamp and size do not prove this is the
        // same PDF. Force the normal scanner to match the backup by digest.
        try stage.write { db in
            try db.execute(sql: """
                UPDATE score SET missingFilename = filename, filename = '.Missing/' || id
                WHERE bookmarkID IS NULL AND deletedAt IS NULL AND missingFilename IS NULL
                """)
        }
    }

    private static func openReadOnly(_ url: URL) throws -> DatabaseQueue {
        var config = Configuration()
        config.readonly = true // A disappeared backup must never become an empty library.
        return try DatabaseQueue(path: url.path, configuration: config)
    }

    private static func validate(_ stage: DatabaseQueue) throws {
        let migrator = AppDatabase.migrator
        try stage.read { db in
            let completed = try migrator.completedMigrations(db)
            guard !completed.isEmpty, try Set(completed) == migrator.appliedIdentifiers(db),
                  try !migrator.hasSchemaChanges(db),
                  try String.fetchOne(db, sql: "PRAGMA integrity_check(1)") == "ok"
            else { throw CocoaError(.fileReadCorruptFile) }
            try db.checkForeignKeys()
        }
    }

    struct TrashSnapshot: Sendable {
        private let store: ScoreStore
        private let files: [Score: DiskFile]
        private var moved: [(archived: Score, active: Score?)] = []

        init(_ db: Database, store: ScoreStore) throws {
            self.store = store
            files = try Self.deleted(db).reduce(into: [:]) { result, score in
                result[score] = try Self.file(for: score, store: store)
            }
        }

        private static func deleted(_ db: Database) throws -> [Score] {
            try Score.filter(Column("bookmarkID") == nil && Column("deletedAt") != nil).fetchAll(db)
        }

        private static func file(for score: Score, store: ScoreStore) throws -> DiskFile? {
            _ = try score.originalTrashFilename()
            let url = store.fileURL(for: score)
            // Older restores could retain a trash record for a PDF already
            // restored to Documents. Ignore only confirmed missing paths.
            var info = stat()
            if lstat(url.path, &info) != 0, errno == ENOENT { return nil }
            return try DiskFile(url: url)
        }

        // A numbered recovery keeps the original's physical identity. Its
        // former name can already belong to a separate, byte-identical copy.
        private func activeCopy(of old: Score, in db: Database) throws -> Score? {
            guard let id = old.id, let identity = old.fileIdentity,
                  let row = try Score.available.filter(Column("id") == id).fetchOne(db),
                  row.addedAt == old.addedAt, row.sha256 == old.sha256,
                  row.legacyPDFLength == old.legacyPDFLength, row.fileIdentity == identity,
                  let file = try? DiskFile(url: store.fileURL(for: row)),
                  file.identity == identity, file.change == row.fileChange else { return nil }
            return row
        }

        func verifyMatches(in stage: DatabaseQueue) throws {
            try stage.read { db in
                for (old, active) in moved {
                    if let active {
                        if try activeCopy(of: old, in: db)?.filename == active.filename { continue }
                    } else {
                        // Older backups can lack file identity. Accept the scanner's
                        // digest fallback only when there is no competing candidate.
                        let same = Column("bookmarkID") == nil && Column("sha256") == old.sha256
                        if try Score.filter(same && Column("deletedAt") == nil).fetchCount(db) <= 1
                            || Score.available.filter(same).fetchCount(db) == 0 { continue }
                    }
                    throw CocoaError(.fileWriteUnknown, userInfo: [
                        NSLocalizedDescriptionKey: "Could not identify the restored copy of “\(old.title)”. The library was not changed."
                    ])
                }
            }
        }

        func validate(in db: Database) throws {
            // Trash moves, restores and purges all run on this same queue.
            guard try Self(db, store: store).files == files,
                  try moved.allSatisfy({ try activeCopy(of: $0.archived, in: db) == $0.active }) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Recently Deleted changed during restore. Please try again."
                ])
            }
        }

        /// Follow the actual deletion state on this device, without moving
        /// files or starting a new seven-day period.
        mutating func reconcile(in stage: DatabaseQueue) throws {
            let liveNames = Set(files.keys.map(\.filename))
            let archived = try stage.read { try Self.deleted($0) }
            var missing: [Score] = []
            for old in archived where !liveNames.contains(old.filename) {
                if let file = try Self.file(for: old, store: store) {
                    // A recovery snapshot may be the last record of a hidden PDF.
                    try store.verifyBytes(of: old, file: file)
                } else {
                    missing.append(old)
                }
            }
            moved = try store.dbQueue.read { db in
                try missing.map { ($0, try activeCopy(of: $0, in: db)) }
            }
            try stage.write { db in
                for (old, active) in moved {
                    let name = try active?.filename ?? old.originalTrashFilename()
                    try db.execute(sql: """
                        UPDATE score SET filename = '.Missing/' || id, missingFilename = ?, deletedAt = NULL
                        WHERE id = ? AND bookmarkID IS NULL
                        """, arguments: [name, old.id])
                }
                for (current, file) in files {
                    try Task.checkCancellation()
                    let name = try current.originalTrashFilename()
                    try store.verifyBytes(of: current, file: file)
                    guard let old = try Score.fetchOne(db, key: current.id), !old.isBookmark,
                          old.sha256 == current.sha256, old.legacyPDFLength == current.legacyPDFLength,
                          old.missingFilename == name || old.filename == current.filename else {
                        throw CocoaError(.fileWriteUnknown, userInfo: [
                            NSLocalizedDescriptionKey: "Restore “\(current.title)” from Recently Deleted before loading this backup."
                        ])
                    }
                    try DropboxDismissal.remember(old, in: db)
                    try db.execute(sql: """
                        UPDATE score SET filename = ?, missingFilename = NULL, deletedAt = ? WHERE id = ? AND bookmarkID IS NULL
                        """, arguments: [current.filename, current.deletedAt, current.id])
                }
            }
        }
    }

    private func publish(_ stage: DatabaseQueue, into target: DatabaseQueue, work: URL, trash: TrashSnapshot) throws -> URL {
        let folder = try BackupDirectory(directory)
        let recovery = url(named: "Before Restore \(UUID().uuidString)")
        let temporary = work.appendingPathComponent("recovery.sqlite")
        // Keep the last recovery snapshot and SQLite's atomic replacement in
        // one live queue slot. No intervening writer can lose a committed edit.
        try target.writeWithoutTransaction { live in
            try trash.validate(in: live)
            try Self.save(live, at: temporary)
            try Task.checkCancellation()
            try folder.install(temporary.path, as: recovery.lastPathComponent)
            do {
                try stage.writeWithoutTransaction { try $0.backup(to: live) }
            } catch {
                try? folder.remove(recovery.lastPathComponent)
                throw error
            }
            // SQLite backup bypasses update hooks. The swap already committed,
            // so an observer failure must never report a failed restore.
            do {
                try live.inTransaction {
                    try live.notifyChanges(in: .fullDatabase)
                    return .commit
                }
            } catch {
                DebugLog.write("restore observer refresh failed: \(error.localizedDescription)")
            }
        }
        return recovery
    }

    func delete(_ backups: [BackupFile]) throws {
        try Self.publication.withLock {
            let folder = try BackupDirectory(directory)
            // Check the whole selection before removing even one file.
            for backup in backups { try validate(backup, in: folder) }
            for backup in backups { try folder.remove(backup.url.lastPathComponent) }
        }
    }

    func rename(_ backup: BackupFile, to name: String) throws {
        let destination = url(named: try manualName(name)).lastPathComponent
        let old = backup.url.lastPathComponent
        try Self.publication.withLock {
            let folder = try BackupDirectory(directory)
            try validate(backup, in: folder)
            if old == destination { return }
            try folder.install(old, from: folder.fd, as: destination)
            do { try folder.remove(old) }
            catch {
                try? folder.remove(destination)
                throw error
            }
        }
    }
}

/// Pin the Backups directory. Even if its path is switched to a symlink
/// during a backup, every publication stays in the originally opened folder.
private final class BackupDirectory {
    let fd: Int32

    init(_ url: URL, create: Bool = false) throws {
        if create, mkdir(url.path, 0o700) != 0, errno != EEXIST { throw Self.failure() }
        fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { throw Self.failure() }
    }

    deinit { _ = close(fd) }

    private static func failure() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    func file(_ url: URL) throws -> BackupFile? {
        let name = url.lastPathComponent
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw Self.failure()
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw CocoaError(.fileReadInvalidFileName) }
        #if canImport(Darwin)
        let time = info.st_birthtimespec
        let modified = info.st_mtimespec
        #else
        let time = info.st_mtim
        let modified = time
        #endif
        // A temporary hard link changes ctime. File identity, birth and
        // modification times remain stable while the selection is pinned.
        let generation = "\(info.st_dev):\(info.st_ino):\(time.tv_sec):\(time.tv_nsec):\(modified.tv_sec):\(modified.tv_nsec)"
        let created = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
        return BackupFile(url: url, size: Int64(info.st_size), createdAt: created, generation: generation)
    }

    func link(_ path: String, from source: Int32 = AT_FDCWD, as name: String) throws -> Bool {
        if linkat(source, path, fd, name, 0) == 0 { return true }
        if errno == EEXIST { return false }
        throw Self.failure()
    }

    func install(_ path: String, from source: Int32 = AT_FDCWD, as name: String) throws {
        guard try link(path, from: source, as: name) else { throw CocoaError(.fileWriteFileExists) }
    }

    func replace(_ name: String, with path: String, from source: Int32 = AT_FDCWD) throws {
        guard renameat(source, path, fd, name) == 0 else { throw Self.failure() }
    }

    func remove(_ name: String) throws {
        guard unlinkat(fd, name, 0) == 0 else { throw Self.failure() }
    }
}
