import Foundation
import Observation

@MainActor
@Observable
final class DropboxService {
    enum Activity: Equatable {
        case idle
        case working(String)
    }

    let store: ScoreStore
    let transfers = TransferCenter()
    let appKey = DropboxAuth.appKey

    private(set) var accounts: [DropboxAccount] = DropboxCredentialStore.loadAccounts()
    private(set) var syncConfigs: [String: DropboxSyncConfig] = [:]
    private(set) var originIndex: [String: Score] = [:]
    private(set) var removedScores: [Score] = []
    private(set) var activity: [String: Activity] = [:]
    private(set) var reauthNeeded: Set<String> = []
    var statusMessage: String?
    var errorMessage: String?

    @ObservationIgnored private var clients: [String: DropboxClient] = [:]
    @ObservationIgnored private var pendingManual: DropboxPKCE?
    @ObservationIgnored private var lastForegroundCheck = Date.distantPast
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var appIsActive = false
    @ObservationIgnored private var restoringLibrary = false

    var isConfigured: Bool { !appKey.isEmpty }

    init(store: ScoreStore) {
        self.store = store
        Task { await reloadState() }
    }

    func isSignedIn(_ account: DropboxAccount) -> Bool {
        DropboxCredentialStore.refreshToken(for: account.id) != nil && !reauthNeeded.contains(account.id)
    }

    // MARK: Sign-in

    func signInWithBrowser() async {
        guard isConfigured else { errorMessage = DropboxError.notConfigured.localizedDescription; return }
        let pkce = DropboxPKCE()
        do {
            let grant = try await DropboxAuth.signInWithBrowser(appKey: appKey, pkce: pkce)
            try await finishSignIn(grant)
        } catch DropboxError.authCancelled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func manualAuthorizationURL() -> URL? {
        guard isConfigured else { return nil }
        let pkce = DropboxPKCE()
        pendingManual = pkce
        return DropboxAuth.authorizeURL(appKey: appKey, pkce: pkce, usingRedirect: false)
    }

    func signIn(withCode code: String) async -> Bool {
        guard let pkce = pendingManual else { return false }
        do {
            let grant = try await DropboxAuth.exchange(appKey: appKey, code: code, verifier: pkce.verifier, usingRedirect: false)
            try await finishSignIn(grant)
            pendingManual = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func finishSignIn(_ grant: DropboxTokenGrant) async throws {
        guard let refreshToken = grant.refreshToken else { throw DropboxError.invalidResponse }
        let account = try await DropboxAuth.accountInfo(accessToken: grant.accessToken)
        try DropboxCredentialStore.saveRefreshToken(refreshToken, for: account.id)
        clients[account.id] = nil
        reauthNeeded.remove(account.id)
        accounts.removeAll { $0.id == account.id }
        accounts.append(account)
        DropboxCredentialStore.saveAccounts(accounts)
        await runMaintenance(for: account, force: true)
    }

    func logOut(_ account: DropboxAccount) async {
        if let client = clients[account.id] {
            await client.revokeToken()
        }
        DropboxCredentialStore.deleteRefreshToken(for: account.id)
        clients[account.id] = nil
        reauthNeeded.remove(account.id)
    }

    func delete(_ account: DropboxAccount) async {
        await logOut(account)
        accounts.removeAll { $0.id == account.id }
        DropboxCredentialStore.saveAccounts(accounts)
        try? await store.unlinkAccount(account.id)
        await reloadState()
    }

    func client(for account: DropboxAccount) -> DropboxClient? {
        if let client = clients[account.id] { return client }
        guard isConfigured, let token = DropboxCredentialStore.refreshToken(for: account.id) else { return nil }
        let client = DropboxClient(appKey: appKey, refreshToken: token)
        clients[account.id] = client
        return client
    }

    func worker(for account: DropboxAccount) -> DropboxTransferWorker? {
        client(for: account).map { DropboxTransferWorker(accountID: account.id, client: $0, store: store, center: transfers) }
    }

    func noteFailure(_ error: Error, account: DropboxAccount) {
        if case DropboxError.reauthRequired = error {
            reauthNeeded.insert(account.id)
            clients[account.id] = nil
        } else if !(error is CancellationError) {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Transfers

    func download(_ entries: [DropboxEntry], from account: DropboxAccount, policy: ConflictPolicy) {
        launchManualBatch(entries, account: account) { worker, entry in
            guard entry.isPDF else { return }
            try await worker.download(entry, policy: policy)
        }
    }

    func upload(_ scores: [Score], to folder: String, account: DropboxAccount, overwriting: Set<String>) {
        launchManualBatch(scores, account: account) { worker, score in
            let policy: ConflictPolicy = overwriting.contains(score.filename) ? .overwrite : .duplicate
            try await worker.upload(score, toFolder: folder, policy: policy)
        }
    }

    private func launchManualBatch<Element>(_ items: [Element], account: DropboxAccount,
                                            transfer: @escaping @MainActor (DropboxTransferWorker, Element) async throws -> Void) {
        guard let worker = worker(for: account) else { return }
        transfers.launch { [self] in
            await worker.runManualBatch(items, transfer: transfer) { error in
                noteFailure(error, account: account)
            }
            await reloadState()
        }
    }

    func createFolder(named name: String, in parentPath: String, account: DropboxAccount) async -> Bool {
        guard let client = client(for: account) else { return false }
        do {
            try await client.createFolder(path: "\(parentPath)/\(name)")
            return true
        } catch {
            noteFailure(error, account: account)
            return false
        }
    }

    func stopTransfers() {
        transfers.cancelAll()
    }

    func pauseForRestore() async {
        restoringLibrary = true
        await transfers.drain()
    }

    func resumeAfterRestore() { restoringLibrary = false }

    // MARK: Sync and updates

    func checkForUpdates(account: DropboxAccount) {
        transfers.launch { [self] in await runMaintenance(for: account, force: true) }
    }

    func syncNow(account: DropboxAccount) {
        checkForUpdates(account: account)
    }

    func runMaintenance(for account: DropboxAccount, force: Bool) async {
        guard let client = client(for: account) else { return }
        if case .working = activity[account.id] { return }
        activity[account.id] = .working("Checking Dropbox")
        defer { activity[account.id] = .idle }
        let engine = DropboxSyncEngine(accountID: account.id, client: client, store: store, center: transfers)
        do {
            var summary = try await engine.checkForUpdates()
            if let config = try await store.syncConfig(accountID: account.id) {
                let synced = try await engine.syncFolder(config)
                summary.downloaded += synced.downloaded
                summary.updated += synced.updated
                summary.uploaded += synced.uploaded
                summary.removedRemotely += synced.removedRemotely
            }
            if force || !summary.isEmpty { statusMessage = "\(account.displayName): \(summary.text)" }
        } catch {
            noteFailure(error, account: account)
        }
        await reloadState()
    }

    func updateSyncConfig(_ config: DropboxSyncConfig, resetting: Bool = false) async {
        var config = config
        if resetting { config.cursor = nil }
        try? await store.saveSyncConfig(config)
        await reloadState()
    }

    func disableSync(account: DropboxAccount) async {
        try? await store.removeSyncConfig(accountID: account.id)
        await reloadState()
    }

    func removeFromLibrary(_ score: Score) async {
        try? await store.deleteRemovedDropboxScore(score)
        await reloadState()
    }

    func keepLocally(_ score: Score) async {
        try? await store.keepRemovedDropboxScore(score)
        await reloadState()
    }

    func reloadState() async {
        syncConfigs = Dictionary(uniqueKeysWithValues: ((try? await store.syncConfigs()) ?? []).map { ($0.accountID, $0) })
        originIndex = (try? await store.originIndex()) ?? [:]
        removedScores = (try? await store.removedFromDropbox()) ?? []
    }

    func conflicts(for entries: [DropboxEntry], account: DropboxAccount) async -> Set<String> {
        (try? await store.conflictingEntryIDs(accountID: account.id, entries: entries.filter(\.isPDF))) ?? []
    }

    // MARK: Lifecycle

    func appDidBecomeActive() {
        appIsActive = true
        startPolling()
        guard Date().timeIntervalSince(lastForegroundCheck) > 60 else { return }
        checkAllAccounts()
    }

    func appDidResignActive() {
        appIsActive = false
    }

    private func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(180))
                guard let self, self.appIsActive else { continue }
                self.checkAllAccounts()
            }
        }
    }

    private func checkAllAccounts() {
        guard isConfigured, !restoringLibrary else { return }
        lastForegroundCheck = Date()
        for account in accounts where isSignedIn(account) {
            transfers.launch { [self] in await runMaintenance(for: account, force: false) }
        }
    }
}
