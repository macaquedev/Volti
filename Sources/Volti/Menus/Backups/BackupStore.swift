import Foundation
import GRDB

struct BackupFile: Identifiable, Hashable, Sendable {
    let url: URL
    let size: Int64
    let createdAt: Date

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

/// Library backups are full copies of the metadata database (scores, setlists, bookmarks, flags).
struct BackupStore: Sendable {
    static let shared = BackupStore()
    static let automaticName = "Automatic Backup"
    static let previousAutomaticName = "Automatic Backup (previous)"
    static let fileExtension = "voltibackup"
    private static let automaticInterval: TimeInterval = 24 * 60 * 60

    var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Backups", isDirectory: true)
    }

    func list() -> [BackupFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls
            .filter { $0.pathExtension == Self.fileExtension }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return BackupFile(url: url, size: Int64(values?.fileSize ?? 0), createdAt: values?.creationDate ?? .distantPast)
            }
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

    @discardableResult
    func create(named name: String, from source: DatabaseQueue) async throws -> URL {
        let destination = url(named: name)
        try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            let target = try DatabaseQueue(path: destination.path)
            try source.backup(to: target)
            try target.close()
        }.value
        return destination
    }

    func createManual(from source: DatabaseQueue) async throws {
        let stamp = Date().formatted(.dateTime.year().month(.abbreviated).day().hour().minute())
        try await create(named: "Backup \(stamp)".replacingOccurrences(of: ":", with: "."), from: source)
    }

    func makeAutomaticBackupIfDue(from source: DatabaseQueue) async {
        let current = url(named: Self.automaticName)
        let created = (try? current.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        if let created, Date().timeIntervalSince(created) < Self.automaticInterval { return }
        let previous = url(named: Self.previousAutomaticName)
        if created != nil {
            try? FileManager.default.removeItem(at: previous)
            try? FileManager.default.moveItem(at: current, to: previous)
        }
        do {
            try await create(named: Self.automaticName, from: source)
        } catch {
            DebugLog.write("automatic backup failed: \(error.localizedDescription)")
        }
    }

    /// Replaces the live library metadata with the backup, then brings its schema up to date.
    func restore(_ backup: BackupFile, into target: DatabaseQueue) async throws {
        try await Task.detached(priority: .userInitiated) {
            let source = try DatabaseQueue(path: backup.url.path)
            try source.backup(to: target)
            try source.close()
            try AppDatabase.migrator.migrate(target)
        }.value
    }

    func delete(_ backups: [BackupFile]) {
        for backup in backups { try? FileManager.default.removeItem(at: backup.url) }
    }

    func rename(_ backup: BackupFile, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try FileManager.default.moveItem(at: backup.url, to: url(named: trimmed))
    }
}
