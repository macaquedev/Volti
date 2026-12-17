import Foundation

struct DropboxTransferWorker: Sendable {
    let accountID: String
    let client: DropboxClient
    let store: ScoreStore
    let center: TransferCenter

    @discardableResult
    func download(_ entry: DropboxEntry, policy: ConflictPolicy, automatic: Bool = false) async throws -> Score? {
        let ticket = await center.begin(name: entry.name, direction: .download)
        let center = center
        do {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("dropbox-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            let remote = try await client.download(fileID: entry.id, to: temporary) { fraction in
                Task { @MainActor in center.update(ticket, progress: fraction) }
            }
            try Task.checkCancellation()
            // A rename during the transfer must not redirect an approved overwrite.
            guard remote.id == entry.id, remote.isPDF,
                  policy != .overwrite || automatic || remote.name == entry.name else {
                throw DropboxError.invalidResponse
            }
            let score = try await store.installDownload(from: temporary, remote: remote, accountID: accountID, policy: policy, automatic: automatic)
            await center.finish(ticket, error: nil)
            return score
        } catch {
            await center.finish(ticket, error: error)
            throw error
        }
    }

    @discardableResult
    func upload(_ score: Score, toFolder folder: String, policy: ConflictPolicy) async throws -> Bool {
        guard policy != .cancel, let score = try await store.currentDropboxScore(score) else { return false }
        let ticket = await center.begin(name: score.filename, direction: .upload)
        let center = center
        do {
            guard (score.legacyPDFLength ?? score.fileSize) <= DropboxClient.maximumUploadSize else {
                throw DropboxError.tooLarge
            }
            // Upload only the verified source revision. A delayed network
            // request must never reopen a library path after a replacement.
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try store.pdfSource(for: score).data().write(to: temporary, options: .withoutOverwriting)
            try Task.checkCancellation()
            let remote = try await client.upload(
                fileURL: temporary, to: "\(folder)/\(score.filename)",
                overwrite: policy == .overwrite
            ) { fraction in
                Task { @MainActor in center.update(ticket, progress: fraction) }
            }
            try Task.checkCancellation()
            if score.dropboxFileID == nil {
                try await store.linkOrigin(for: score, accountID: accountID, remote: remote)
            }
            await center.finish(ticket, error: nil)
            return true
        } catch {
            await center.finish(ticket, error: error)
            throw error
        }
    }

    @MainActor
    func runManualBatch<Element>(_ items: [Element],
                                 transfer: @MainActor (DropboxTransferWorker, Element) async throws -> Void,
                                 onFailure: @MainActor (Error) -> Void) async {
        for item in items {
            do {
                try await transfer(self, item)
            } catch {
                onFailure(error)
                if error is CancellationError { break }
            }
        }
    }
}
