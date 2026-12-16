import Foundation

struct SyncSummary: Sendable {
    var downloaded = 0
    var updated = 0
    var uploaded = 0
    var removedRemotely = 0

    var isEmpty: Bool { downloaded + updated + uploaded + removedRemotely == 0 }

    var text: String {
        if isEmpty { return "Everything is up to date." }
        return [
            (downloaded, "downloaded"), (updated, "updated"), (uploaded, "uploaded"), (removedRemotely, "removed on Dropbox"),
        ].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

struct DropboxSyncEngine: Sendable {
    let accountID: String
    let client: DropboxClient
    let store: ScoreStore
    let center: TransferCenter

    private var worker: DropboxTransferWorker {
        DropboxTransferWorker(accountID: accountID, client: client, store: store, center: center)
    }

    @concurrent func syncFolder(_ config: DropboxSyncConfig) async throws -> SyncSummary {
        try await refreshMirror(config)
        var summary = try await downloadPending()
        if config.uploadLocalImports { summary.uploaded = try await uploadLocalImports(config) }
        try await store.markSynced(accountID: accountID)
        return summary
    }

    @concurrent func checkForUpdates() async throws -> SyncSummary {
        let mirrored = Set(try await store.mirroredFiles(accountID: accountID).map(\.fileID))
        var summary = SyncSummary()
        for score in try await store.scoresWithOrigin(accountID: accountID) {
            guard let fileID = score.dropboxFileID, !mirrored.contains(fileID) else { continue }
            try Task.checkCancellation()
            do {
                let remote = try await client.metadata(fileID: fileID)
                if remote.rev != score.dropboxRev {
                    if try await worker.download(remote, policy: .overwrite, automatic: true) != nil {
                        summary.updated += 1
                    }
                } else if score.dropboxRemoteDeleted {
                    try await store.linkOrigin(for: score, accountID: accountID, remote: remote)
                }
            } catch DropboxError.notFound {
                if !score.dropboxRemoteDeleted, try await store.flagRemoteDeleted(for: score) {
                    summary.removedRemotely += 1
                }
            }
        }
        return summary
    }

    private func refreshMirror(_ config: DropboxSyncConfig) async throws {
        if let cursor = config.cursor {
            do {
                var page = try await client.listFolderContinue(cursor: cursor)
                while true {
                    try await store.applyRemoteChanges(
                        accountID: accountID, changes: page.changes, cursor: page.cursor,
                        replacingMirror: false, folderPath: config.folderPath)
                    guard page.hasMore else { return }
                    try Task.checkCancellation()
                    page = try await client.listFolderContinue(cursor: page.cursor)
                }
            } catch DropboxError.cursorReset {
                try await store.resetCursor(accountID: accountID)
            }
        }
        let listing = try await client.listFolderEntirely(path: config.folderPath, recursive: config.includeSubfolders)
        try await store.applyRemoteChanges(
            accountID: accountID, changes: listing.entries.map { .entry($0) }, cursor: listing.cursor,
            replacingMirror: true, folderPath: config.folderPath)
    }

    private func downloadPending() async throws -> SyncSummary {
        var summary = SyncSummary()
        for file in try await store.mirroredFiles(accountID: accountID) where file.name.lowercased().hasSuffix(".pdf") {
            try Task.checkCancellation()
            let remote = file.entry
            switch try await store.dropboxOrigin(accountID: accountID, fileID: file.fileID) {
            case .unavailable:
                continue
            case .available(let local):
                guard local.dropboxRev != file.rev else { continue }
                if try await worker.download(remote, policy: .overwrite, automatic: true) != nil {
                    summary.updated += 1
                }
            case .unlinked:
                if try await store.isDismissed(accountID: accountID, fileID: file.fileID) { continue }
                if try await adoptMatchingLocalFile(remote) { continue }
                if try await worker.download(remote, policy: .duplicate, automatic: true) != nil {
                    summary.downloaded += 1
                }
            }
        }
        return summary
    }

    private func adoptMatchingLocalFile(_ remote: DropboxEntry) async throws -> Bool {
        guard let remoteHash = remote.contentHash else { return false }
        for score in try await store.scoresWithoutOrigin() {
            guard score.fileSize == remote.size || score.legacyPDFLength == remote.size,
                  let hashes = try? await store.contentHashes(of: score), hashes.contains(remoteHash)
            else { continue }
            if try await store.linkOrigin(for: score, accountID: accountID, remote: remote) { return true }
        }
        return false
    }

    private func uploadLocalImports(_ config: DropboxSyncConfig) async throws -> Int {
        let remoteHashes = Set(try await store.mirroredFiles(accountID: accountID).compactMap(\.contentHash))
        var uploaded = 0
        for score in try await store.scoresWithoutOrigin() where score.fileSize <= DropboxClient.maximumUploadSize {
            try Task.checkCancellation()
            if let hashes = try? await store.contentHashes(of: score), hashes.contains(where: remoteHashes.contains) { continue }
            if try await worker.upload(score, toFolder: config.folderPath, policy: .duplicate) { uploaded += 1 }
        }
        return uploaded
    }
}
