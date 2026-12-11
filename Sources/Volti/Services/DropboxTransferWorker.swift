import Foundation

struct DropboxTransferWorker: Sendable {
    let accountID: String
    let client: DropboxClient
    let store: ScoreStore
    let center: TransferCenter

    @discardableResult
    func download(_ entry: DropboxEntry, policy: ConflictPolicy) async throws -> Score? {
        let ticket = await center.begin(name: entry.name, direction: .download)
        let center = center
        do {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("dropbox-\(UUID().uuidString).pdf")
            let remote = try await client.download(fileID: entry.id, to: temporary) { fraction in
                Task { @MainActor in center.update(ticket, progress: fraction) }
            }
            let score = try await store.installDownload(from: temporary, remote: remote, accountID: accountID, policy: policy)
            await center.finish(ticket, error: nil)
            return score
        } catch {
            await center.finish(ticket, error: error)
            throw error
        }
    }

    func upload(_ score: Score, toFolder folder: String, policy: ConflictPolicy) async throws {
        guard policy != .cancel else { return }
        let ticket = await center.begin(name: score.filename, direction: .upload)
        let center = center
        do {
            let remote = try await client.upload(
                fileURL: store.fileURL(for: score), to: "\(folder)/\(score.filename)",
                overwrite: policy == .overwrite
            ) { fraction in
                Task { @MainActor in center.update(ticket, progress: fraction) }
            }
            if score.dropboxFileID == nil, let id = score.id {
                try await store.linkOrigin(scoreID: id, accountID: accountID, remote: remote)
            }
            await center.finish(ticket, error: nil)
        } catch {
            await center.finish(ticket, error: error)
            throw error
        }
    }
}
