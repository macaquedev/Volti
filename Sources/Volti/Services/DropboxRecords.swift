import Foundation
import GRDB

struct DropboxSyncConfig: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    static let databaseTableName = "dropbox_sync_config"

    var accountID: String
    var folderPath: String
    var folderDisplay: String
    var includeSubfolders: Bool
    var uploadLocalImports: Bool
    var cursor: String?
    var lastSyncedAt: Date?
}

struct DropboxRemoteFile: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "dropbox_remote_file"

    var accountID: String
    var fileID: String
    var pathLower: String
    var pathDisplay: String
    var name: String
    var rev: String
    var size: Int64
    var serverModified: Date
    var contentHash: String?

    var entry: DropboxEntry {
        DropboxEntry(kind: .file, id: fileID, name: name, pathLower: pathLower, pathDisplay: pathDisplay,
                     rev: rev, size: size, serverModified: serverModified, contentHash: contentHash)
    }
}

struct DropboxDismissal: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "dropbox_dismissed"

    var accountID: String
    var fileID: String

    static func remember(_ score: Score, in db: Database) throws {
        guard let accountID = score.dropboxAccountID, let fileID = score.dropboxFileID else { return }
        try DropboxDismissal(accountID: accountID, fileID: fileID).save(db)
    }
}
