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

    // Only read or replace the row ID inside the serialized write queue.
    // A page turn can arrive before begin has returned its ID.
    @ObservationIgnored private var sessionID: Int64?
    @ObservationIgnored private var scoreID: Int64?
    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var pages = 0
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    init(store: UsageStore) { self.store = store }

    func setConsent(_ granted: Bool) {
        hasConsent = granted
        UserDefaults.standard.set(granted, forKey: Self.consentKey)
        if !granted { stopSession() }
    }

    func refresh() { revision += 1 }

    func stopAndDrain() async {
        stopSession()
        await lastWrite?.value
    }

    private func enqueue(_ write: @escaping @MainActor () async -> Void) {
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            await write()
        }
    }

    func deleteAll() {
        // Keep the visible score, but leave history empty until the next
        // reader sync or page turn. Never carry time or turns across deletion.
        flushTask?.cancel()
        startedAt = nil
        pages = 0
        enqueue { [self] in
            try? await store.deleteAll()
            sessionID = nil
            revision += 1
        }
    }

    /// Call whenever the visible score or the app's activity changes.
    func sync(scoreID newID: Int64?, reading: Bool) {
        let target = reading ? newID : nil
        guard hasConsent else { return stopSession() }
        guard target != scoreID || (target != nil && startedAt == nil) else { return }
        stopSession()
        guard let target else { return }
        scoreID = target
        let start = Date()
        startedAt = start
        pages = 0
        enqueue { [self] in
            sessionID = try? await store.begin(scoreID: target, at: start)
        }
        startFlushing()
    }

    func pageTurned() {
        guard hasConsent, let scoreID else { return }
        if startedAt == nil { sync(scoreID: scoreID, reading: true) }
        pages += 1
    }

    private func startFlushing() {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.flush()
            }
        }
    }

    private func flush() {
        guard let startedAt else { return }
        let seconds = Date().timeIntervalSince(startedAt)
        let turned = pages
        enqueue { [self] in
            guard let sessionID else { return }
            try? await store.update(sessionID: sessionID, seconds: seconds, pagesTurned: turned)
        }
    }

    private func stopSession() {
        flushTask?.cancel()
        flush()
        startedAt = nil
        scoreID = nil
        revision += 1
    }
}
