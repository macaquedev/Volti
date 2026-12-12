import Foundation
import GRDB

extension ScoreStore {
    // MARK: Origin lookups

    func score(accountID: String, fileID: String) throws -> Score? {
        try dbQueue.read { db in
            try Score.filter(Column("dropboxAccountID") == accountID && Column("dropboxFileID") == fileID).fetchOne(db)
        }
    }

    func scoresWithOrigin(accountID: String) throws -> [Score] {
        try dbQueue.read { db in
            try Score.filter(Column("dropboxAccountID") == accountID).fetchAll(db)
        }
    }

    func scoresWithoutOrigin() throws -> [Score] {
        try dbQueue.read { db in try Score.filter(Column("dropboxFileID") == nil).fetchAll(db) }
    }

    /// Size of the file before Volti appended its annotations, when it did: Dropbox may hold that original.
    func originalLength(of score: Score) throws -> Int64? {
        guard let id = score.id else { return nil }
        let length = try dbQueue.read { db in
            try Int64.fetchOne(db, sql: "SELECT baseLength FROM pdfExportState WHERE scoreID = ?", arguments: [id])
        }
        return length.flatMap { $0 < score.fileSize ? $0 : nil }
    }

    /// Dropbox content hashes this score's file may match remotely: as it is, and as it was before annotations were written.
    func contentHashes(of score: Score) throws -> [String] {
        let url = fileURL(for: score)
        var hashes = [try DropboxContentHash.of(url)]
        if let original = try originalLength(of: score) { hashes.append(try DropboxContentHash.of(url, length: original)) }
        return hashes
    }

    func removedFromDropbox() throws -> [Score] {
        try dbQueue.read { db in try Score.filter(Column("dropboxRemoteDeleted") == true).order(Column("title")).fetchAll(db) }
    }

    func originIndex() throws -> [String: Score] {
        let linked = try dbQueue.read { db in try Score.filter(Column("dropboxFileID") != nil).fetchAll(db) }
        return Dictionary(uniqueKeysWithValues: linked.compactMap { score in
            guard let account = score.dropboxAccountID, let file = score.dropboxFileID else { return nil }
            return ("\(account)|\(file)", score)
        })
    }

    func conflictingEntryIDs(accountID: String, entries: [DropboxEntry]) throws -> Set<String> {
        let index = try originIndex()
        return Set(entries.filter { entry in
            index["\(accountID)|\(entry.id)"] == nil
                && FileManager.default.fileExists(atPath: documentsURL.appendingPathComponent(entry.name).path)
        }.map(\.id))
    }

    // MARK: Installing downloads

    func installDownload(from temporary: URL, remote: DropboxEntry, accountID: String, policy: ConflictPolicy) async throws -> Score? {
        let target: String
        if let linked = try score(accountID: accountID, fileID: remote.id) {
            target = linked.filename
        } else {
            let desired = documentsURL.appendingPathComponent(remote.name)
            if FileManager.default.fileExists(atPath: desired.path) {
                switch policy {
                case .cancel: return nil
                case .overwrite: target = remote.name
                case .duplicate: target = uniqueDestination(for: remote.name).lastPathComponent
                }
            } else {
                target = remote.name
            }
        }
        let destination = documentsURL.appendingPathComponent(target)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        try await rescan()
        try await dbQueue.write { db in
            try DropboxDismissal(accountID: accountID, fileID: remote.id).delete(db)
            try Self.linkOrigin(filename: target, accountID: accountID, remote: remote, in: db)
        }
        return try await dbQueue.read { db in try Score.filter(Column("filename") == target).fetchOne(db) }
    }

    func linkOrigin(scoreID: Int64, accountID: String, remote: DropboxEntry) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                UPDATE score SET dropboxAccountID = ?, dropboxFileID = ?, dropboxPath = ?, dropboxRev = ?,
                    dropboxContentHash = ?, dropboxRemoteDeleted = 0 WHERE id = ?
                """, arguments: [accountID, remote.id, remote.pathLower, remote.rev, remote.contentHash, scoreID])
        }
    }

    private static func linkOrigin(filename: String, accountID: String, remote: DropboxEntry, in db: Database) throws {
        try db.execute(sql: """
            UPDATE score SET dropboxAccountID = ?, dropboxFileID = ?, dropboxPath = ?, dropboxRev = ?,
                dropboxContentHash = ?, dropboxRemoteDeleted = 0 WHERE filename = ?
            """, arguments: [accountID, remote.id, remote.pathLower, remote.rev, remote.contentHash, filename])
    }

    func unlink(scoreID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                UPDATE score SET dropboxAccountID = NULL, dropboxFileID = NULL, dropboxPath = NULL,
                    dropboxRev = NULL, dropboxContentHash = NULL, dropboxRemoteDeleted = 0 WHERE id = ?
                """, arguments: [scoreID])
        }
    }

    func flagRemoteDeleted(scoreID: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE score SET dropboxRemoteDeleted = 1 WHERE id = ?", arguments: [scoreID])
        }
    }

    func unlinkAccount(_ accountID: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                UPDATE score SET dropboxAccountID = NULL, dropboxFileID = NULL, dropboxPath = NULL,
                    dropboxRev = NULL, dropboxContentHash = NULL, dropboxRemoteDeleted = 0 WHERE dropboxAccountID = ?
                """, arguments: [accountID])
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
