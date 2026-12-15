import Foundation
import Observation

/// Records which score is on screen, for how long, and how many pages were turned. Writes nothing
/// until the user has accepted the Dashboard consent prompt.
@MainActor
@Observable
final class UsageTracker {
    private static let consentKey = "dashboard.consent"

    let store: UsageStore
    private(set) var hasConsent = UserDefaults.standard.bool(forKey: UsageTracker.consentKey)
    private(set) var revision = 0

    @ObservationIgnored private var sessionID: Int64?
    @ObservationIgnored private var scoreID: Int64?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var pages = 0
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    init(store: UsageStore) { self.store = store }

    func setConsent(_ granted: Bool) {
        hasConsent = granted
        UserDefaults.standard.set(granted, forKey: Self.consentKey)
        if !granted { stopSession() }
    }

    func refresh() { revision += 1 }

    func deleteAll() {
        Task {
            try? await store.deleteAll()
            sessionID = nil
            revision += 1
        }
    }

    /// Call whenever the visible score or the app's activity changes.
    func sync(scoreID newID: Int64?, reading: Bool) {
        let target = reading ? newID : nil
        guard hasConsent else { return stopSession() }
        guard target != scoreID else { return }
        stopSession()
        guard let target else { return }
        scoreID = target
        startedAt = Date()
        pages = 0
        Task {
            let id = try? await store.begin(scoreID: target, at: startedAt)
            guard scoreID == target else { return }
            sessionID = id ?? nil
            startFlushing()
        }
    }

    func pageTurned() {
        guard sessionID != nil else { return }
        pages += 1
    }

    private func startFlushing() {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.flush()
            }
        }
    }

    private func flush() {
        guard let sessionID else { return }
        let seconds = Date().timeIntervalSince(startedAt)
        let turned = pages
        Task { try? await store.update(sessionID: sessionID, seconds: seconds, pagesTurned: turned) }
    }

    private func stopSession() {
        flushTask?.cancel()
        flush()
        sessionID = nil
        scoreID = nil
        revision += 1
    }
}
