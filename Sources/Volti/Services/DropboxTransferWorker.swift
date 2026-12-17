import Foundation

struct DropboxTransferWorker: Sendable {
    let accountID: String
    let client: DropboxClient
    let store: ScoreStore
    let center: TransferCenter

    @discardableResult
    func download(_ entry: DropboxEntry, policy: ConflictPolicy, automatic: Bool = false) async throws -> Score? {
        try await withTransfer(entry.name, direction: .download) { temporary, progress in
            let remote = try await client.download(fileID: entry.id, to: temporary, progress: progress)
            try Task.checkCancellation()
            // A rename during the transfer must not redirect an approved overwrite.
            guard remote.id == entry.id, remote.isPDF,
                  policy != .overwrite || automatic || remote.name == entry.name else {
                throw DropboxError.invalidResponse
            }
            return try await store.installDownload(from: temporary, remote: remote, accountID: accountID,
                                                   policy: policy, automatic: automatic)
        }
    }

    @discardableResult
    func upload(_ score: Score, toFolder folder: String, policy: ConflictPolicy) async throws -> Bool {
        guard policy != .cancel, let score = try await store.currentDropboxScore(score) else { return false }
        return try await withTransfer(score.filename, direction: .upload) { temporary, progress in
            guard (score.legacyPDFLength ?? score.fileSize) <= DropboxClient.maximumUploadSize else {
                throw DropboxError.tooLarge
            }
            // Upload only the verified source revision. A delayed network
            // request must never reopen a library path after a replacement.
            try store.pdfSource(for: score).data().write(to: temporary, options: .withoutOverwriting)
            try Task.checkCancellation()
            let remote = try await client.upload(
                fileURL: temporary, to: "\(folder)/\(score.filename)",
                overwrite: policy == .overwrite, progress: progress
            )
            try Task.checkCancellation()
            if score.dropboxFileID == nil {
                try await store.linkOrigin(for: score, accountID: accountID, remote: remote)
            }
            return true
        }
    }

    private func withTransfer<Value: Sendable>(
        _ name: String, direction: TransferDirection,
        perform: (URL, @escaping @Sendable (Double) -> Void) async throws -> Value
    ) async throws -> Value {
        let ticket = await center.begin(name: name, direction: direction)
        do {
            let prefix = direction == .upload ? "upload" : "dropbox"
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temporary) }
            let value = try await perform(temporary) { [center] fraction in
                Task { @MainActor in center.update(ticket, progress: fraction) }
            }
            await center.finish(ticket, error: nil)
            return value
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
