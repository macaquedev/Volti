import Foundation
import GRDB

/// A missing local copy still owns its remote ID. It must not be adopted or downloaded as a new score.
enum DropboxOrigin: Sendable {
    case available(Score), unavailable, unlinked
}

extension ScoreStore {
    // MARK: Origin lookups

    /// A scan can lag behind a move or replacement in Files. Keep the origin
    /// reserved, but never follow a redirected path or a virtual library key.
    private func hasDropboxFile(_ score: Score) -> Bool {
        guard !score.isBookmark, !score.isDeleted, score.missingFilename == nil,
              !score.filename.unicodeScalars.contains("/"), !score.filename.unicodeScalars.contains("\0") else { return false }
        let url = fileURL(for: score)
        return ScoreDestinations.isLibraryPDF(url, in: documentsURL) && (try? DiskFile(url: url)) != nil
    }

    func dropboxOrigin(accountID: String, fileID: String) throws -> DropboxOrigin {
        let linked = try dbQueue.read { db in
            try Score.filter(Column("bookmarkID") == nil)
                .filter(Column("dropboxAccountID") == accountID && Column("dropboxFileID") == fileID).fetchOne(db)
        }
        guard let linked else { return .unlinked }
        guard hasDropboxFile(linked) else { return .unavailable }
        return .available(linked)
    }

    /// A transfer or metadata lookup can outlive the local file or its
    /// Dropbox link. Use this predicate on the write itself to avoid a gap
    /// between checking the snapshot and applying a late network result.
    private static func matchingOrigin(_ score: Score) -> QueryInterfaceRequest<Score> {
        Score.available
            .filter(Column("id") == score.id)
            .filter(Column("filename") == score.filename)
            .filter(Column("sha256") == score.sha256)
            .filter(Column("legacyPDFLength") == score.legacyPDFLength)
            .filter(Column("dropboxAccountID") == score.dropboxAccountID)
            .filter(Column("dropboxFileID") == score.dropboxFileID)
            .filter(Column("dropboxRev") == score.dropboxRev)
            .filter(Column("dropboxRemoteDeleted") == score.dropboxRemoteDeleted)
    }

    func currentDropboxScore(_ score: Score) throws -> Score? {
        guard score.id != nil, hasDropboxFile(score) else { return nil }
        return try dbQueue.read { db in try Self.matchingOrigin(score).fetchOne(db) }
    }

    func deleteRemovedDropboxScore(_ score: Score) async throws {
        guard let current = try currentDropboxScore(score), current.dropboxRemoteDeleted else { return }
        try await permanentlyRemove(current) { db in
            guard try Self.matchingOrigin(current).fetchOne(db) != nil else { throw CocoaError(.fileReadUnknown) }
        }
    }

    func scoresWithOrigin(accountID: String) throws -> [Score] {
        try dbQueue.read { db in
            try Score.available.filter(Column("dropboxAccountID") == accountID).fetchAll(db)
        }
    }

    func scoresWithoutOrigin() throws -> [Score] {
        try dbQueue.read { db in try Score.available.filter(Column("dropboxFileID") == nil).fetchAll(db) }
    }

    /// Dropbox content hashes this score's file may match remotely: as it is, and as it was before annotations were written.
    func contentHashes(of score: Score) throws -> [String] {
        guard let current = try currentDropboxScore(score) else { throw CocoaError(.fileReadNoSuchFile) }
        let url = fileURL(for: current)
        var hashes = [try DropboxContentHash.of(url)]
        if let original = current.legacyPDFLength { hashes.append(try DropboxContentHash.of(url, length: original)) }
        return hashes
    }

    func removedFromDropbox() throws -> [Score] {
        try dbQueue.read { db in try Score.available.filter(Column("dropboxRemoteDeleted") == true).order(Column("title")).fetchAll(db) }
    }

    func originIndex() throws -> [String: Score] {
        // Older concurrent uploads could leave duplicate origin rows.
        let linked = try dbQueue.read { db in
            try Score.available.filter(Column("dropboxFileID") != nil).order(Column("id")).fetchAll(db)
        }
        return Dictionary(linked.compactMap { score in
            guard let account = score.dropboxAccountID, let file = score.dropboxFileID else { return nil }
            return ("\(account)|\(file)", score)
        }, uniquingKeysWith: { first, _ in first })
    }

    func conflictingEntryIDs(accountID: String, entries: [DropboxEntry]) throws -> Set<String> {
        let index = try originIndex()
        return Set(entries.filter { entry in
            index["\(accountID)|\(entry.id)"] == nil
                && FileManager.default.fileExists(atPath: documentsURL.appendingPathComponent(entry.name).path)
        }.map(\.id))
    }

    // MARK: Installing downloads

    /// An automatic download may match an absent score under a different remote ID or name.
    private func wouldRestoreMissingScore(_ temporary: URL, replacing name: String? = nil) throws -> Bool {
        let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let candidates = try dbQueue.read { db in
            var query = Score.filter(Column("bookmarkID") == nil && Column("deletedAt") == nil && Column("fileSize") == size)
            if let name { query = query.filter(Column("missingFilename") == name) }
            return try query.fetchAll(db)
        }
        // Foreground sync can start before the Documents scan has noticed a missing file.
        let absent = candidates.filter { !hasDropboxFile($0) }
        guard !absent.isEmpty else { return false }
        let hash = try FileHash.sha256(of: temporary)
        return absent.contains { $0.sha256 == hash }
    }

    func installDownload(
        from temporary: URL, remote: DropboxEntry, accountID: String, policy: ConflictPolicy, automatic: Bool = false
    ) async throws -> Score? {
        guard remote.isPDF, !remote.name.contains("/"), !remote.name.contains("\0") else {
            throw DropboxError.invalidResponse
        }
        let target: String
        switch try dropboxOrigin(accountID: accountID, fileID: remote.id) {
        case .unavailable:
            if automatic { return nil }
            throw CocoaError(.fileReadNoSuchFile)
        case .available(let linked):
            if automatic, try wouldRestoreMissingScore(temporary, replacing: linked.filename) { return nil }
            return try await replaceLinkedFile(linked, from: temporary, remote: remote, accountID: accountID)
        case .unlinked:
            // Automatic overwrites are revisions of linked scores only. The
            // link may have been removed while the download was in flight.
            if automatic && policy == .overwrite { return nil }
            if automatic, try wouldRestoreMissingScore(temporary) { return nil }
            let destination = policy == .duplicate
                ? uniqueDestination(for: remote.name)
                : documentsURL.appendingPathComponent(remote.name, isDirectory: false)
            // Only Duplicate may choose a different name. Never redirect a
            // hidden remote's overwrite to a visible score with a similar name.
            guard ScoreDestinations.isLibraryPDF(destination, in: documentsURL) else {
                if policy == .cancel { return nil }
                throw CocoaError(.fileWriteInvalidFileName)
            }
            target = destination.lastPathComponent
            let manager = FileManager.default
            if policy == .overwrite, manager.fileExists(atPath: destination.path) {
                _ = try DiskFile(url: destination) // Never replace a directory or a symlink.
                _ = try manager.replaceItemAt(destination, withItemAt: temporary)
            } else {
                if policy == .cancel, manager.fileExists(atPath: destination.path) { return nil }
                try manager.moveItem(at: temporary, to: destination)
            }
        }
        try await rescan()
        return try await dbQueue.write { db in
            let targetScore = Score.available.filter(Column("filename") == target)
            guard let target = try targetScore.fetchOne(db),
                  try Self.linkOrigin(target, accountID: accountID, remote: remote, in: db) else { return nil }
            try DropboxDismissal(accountID: accountID, fileID: remote.id).delete(db)
            return try targetScore.fetchOne(db)
        }
    }

    /// A download of a known remote ID is an accepted revision, even though
    /// the local inode changes. Never infer this from a matching path alone.
    private func replaceLinkedFile(
        _ score: Score, from temporary: URL, remote: DropboxEntry, accountID: String
    ) async throws -> Score {
        let source = try CopySource(score, store: self, offset: 0)
        try verifyBytes(of: score, file: source.file)
        let scan = try ScannedFile(file: DiskFile(url: temporary))
        if let expected = remote.contentHash, try DropboxContentHash.of(temporary) != expected {
            throw CocoaError(.fileReadCorruptFile)
        }
        let backup = documentsURL.appendingPathComponent(".previous-\(UUID().uuidString)")
        let result = try await scanner.movingFiles(in: self) { db, move in
            var current = try source.current(in: db, store: self)
            guard try Self.matchingOrigin(score).fetchOne(db) != nil,
                  try DiskFile(url: temporary) == scan.file else { throw CocoaError(.fileReadUnknown) }
            try move(source.file.url, backup)
            try move(temporary, source.file.url)
            let old = current
            current.apply(scan)
            try current.updateChanges(db, from: old)
            guard try Self.linkOrigin(current, accountID: accountID, remote: remote, in: db),
                  let updated = try Score.fetchOne(db, key: current.id) else { throw CocoaError(.fileWriteUnknown) }
            try DropboxDismissal(accountID: accountID, fileID: remote.id).delete(db)
            return updated
        }
        try FileManager.default.removeItem(at: backup)
        return result
    }

    @discardableResult
    func linkOrigin(for score: Score, accountID: String, remote: DropboxEntry) throws -> Bool {
        guard hasDropboxFile(score) else { return false }
        return try dbQueue.write { db in
            try Self.linkOrigin(score, accountID: accountID, remote: remote, in: db)
        }
    }

    private static func linkOrigin(
        _ score: Score, accountID: String, remote: DropboxEntry, in db: Database
    ) throws -> Bool {
        // A different local score may have claimed this origin during the
        // transfer. Even missing scores reserve their remote identities.
        guard !score.isBookmark, let id = score.id else { return false }
        let claimed = Score.filter(Column("bookmarkID") == nil)
            .filter(Column("dropboxAccountID") == accountID && Column("dropboxFileID") == remote.id)
            .filter(Column("id") != id)
        guard try claimed.fetchCount(db) == 0 else { return false }
        return try matchingOrigin(score).updateAll(db,
            Column("dropboxAccountID").set(to: accountID), Column("dropboxFileID").set(to: remote.id),
            Column("dropboxPath").set(to: remote.pathLower), Column("dropboxRev").set(to: remote.rev),
            Column("dropboxContentHash").set(to: remote.contentHash), Column("dropboxRemoteDeleted").set(to: false)) == 1
    }

    private static func clearDropboxOrigin(_ scores: QueryInterfaceRequest<Score>, in db: Database) throws {
        _ = try scores.updateAll(db,
            Column("dropboxAccountID").set(to: String?.none), Column("dropboxFileID").set(to: String?.none),
            Column("dropboxPath").set(to: String?.none), Column("dropboxRev").set(to: String?.none),
            Column("dropboxContentHash").set(to: String?.none), Column("dropboxRemoteDeleted").set(to: false))
    }

    func keepRemovedDropboxScore(_ score: Score) throws {
        guard score.id != nil, score.dropboxRemoteDeleted, hasDropboxFile(score) else { return }
        // Keep applies only to the removed origin displayed in this row.
        try dbQueue.write { db in
            try Self.clearDropboxOrigin(Self.matchingOrigin(score), in: db)
        }
    }

    @discardableResult
    func flagRemoteDeleted(for score: Score) throws -> Bool {
        try dbQueue.write { db in
            try Self.matchingOrigin(score).updateAll(db, Column("dropboxRemoteDeleted").set(to: true)) == 1
        }
    }

    func unlinkAccount(_ accountID: String) throws {
        try dbQueue.write { db in
            try Self.clearDropboxOrigin(Score.filter(Column("dropboxAccountID") == accountID), in: db)
            try DropboxSyncConfig.deleteOne(db, key: accountID)
            try db.execute(sql: "DELETE FROM dropbox_remote_file WHERE accountID = ?", arguments: [accountID])
            try db.execute(sql: "DELETE FROM dropbox_dismissed WHERE accountID = ?", arguments: [accountID])
        }
    }

    // MARK: Synced folder mirror

    func syncConfig(accountID: String) throws -> DropboxSyncConfig? {
        try dbQueue.read { db in try DropboxSyncConfig.fetchOne(db, key: accountID) }
    }

    func syncConfigs() throws -> [DropboxSyncConfig] {
        try dbQueue.read { db in try DropboxSyncConfig.fetchAll(db) }
    }

    func saveSyncConfig(_ config: DropboxSyncConfig) throws {
        try dbQueue.write { db in try config.save(db) }
    }

    func removeSyncConfig(accountID: String) throws {
        try dbQueue.write { db in
            _ = try DropboxSyncConfig.deleteOne(db, key: accountID)
            try db.execute(sql: "DELETE FROM dropbox_remote_file WHERE accountID = ?", arguments: [accountID])
        }
    }

    func mirroredFiles(accountID: String) throws -> [DropboxRemoteFile] {
        try dbQueue.read { db in
            try DropboxRemoteFile.filter(Column("accountID") == accountID).order(Column("pathLower")).fetchAll(db)
        }
    }

    func isDismissed(accountID: String, fileID: String) throws -> Bool {
        try dbQueue.read { db in try DropboxDismissal.fetchOne(db, key: ["accountID": accountID, "fileID": fileID]) != nil }
    }

    func applyRemoteChanges(accountID: String, changes: [DropboxChange], cursor: String, replacingMirror: Bool, folderPath: String) throws {
        try dbQueue.write { db in
            if replacingMirror {
                try db.execute(sql: "DELETE FROM dropbox_remote_file WHERE accountID = ?", arguments: [accountID])
            }
            for case .deleted(let path) in changes {
                let prefix = path + "/"
                try db.execute(sql: """
                    DELETE FROM dropbox_remote_file WHERE accountID = ? AND (pathLower = ? OR substr(pathLower, 1, ?) = ?)
                    """, arguments: [accountID, path, prefix.count, prefix])
                try db.execute(sql: """
                    UPDATE score SET dropboxRemoteDeleted = 1 WHERE dropboxAccountID = ?
                        AND (dropboxPath = ? OR substr(dropboxPath, 1, ?) = ?)
                    """, arguments: [accountID, path, prefix.count, prefix])
            }
            for case .entry(let entry) in changes where entry.kind == .file {
                try DropboxRemoteFile(
                    accountID: accountID, fileID: entry.id, pathLower: entry.pathLower, pathDisplay: entry.pathDisplay,
                    name: entry.name, rev: entry.rev ?? "", size: entry.size ?? 0,
                    serverModified: entry.serverModified ?? Date(), contentHash: entry.contentHash).save(db)
                try db.execute(sql: """
                    UPDATE score SET dropboxRemoteDeleted = 0, dropboxPath = ? WHERE dropboxAccountID = ? AND dropboxFileID = ?
                    """, arguments: [entry.pathLower, accountID, entry.id])
            }
            try db.execute(sql: "UPDATE dropbox_sync_config SET cursor = ? WHERE accountID = ?", arguments: [cursor, accountID])
            if replacingMirror {
                let prefix = folderPath.isEmpty ? "/" : folderPath + "/"
                try db.execute(sql: """
                    UPDATE score SET dropboxRemoteDeleted = 1 WHERE dropboxAccountID = ?
                        AND substr(dropboxPath, 1, ?) = ?
                        AND dropboxFileID NOT IN (SELECT fileID FROM dropbox_remote_file WHERE accountID = ?)
                    """, arguments: [accountID, prefix.count, prefix, accountID])
            }
        }
    }

    func resetCursor(accountID: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE dropbox_sync_config SET cursor = NULL WHERE accountID = ?", arguments: [accountID])
        }
    }

    func markSynced(accountID: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE dropbox_sync_config SET lastSyncedAt = ? WHERE accountID = ?", arguments: [Date(), accountID])
        }
    }
}
