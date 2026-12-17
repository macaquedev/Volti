import Foundation

/// WindowGroup restores this value across launches. Store identities, never
/// stale score metadata or paths. A second request for the same score is distinct.
struct ReaderWindowRequest: Codable, Hashable {
    private let id: UUID
    private let current: PlaybackReference
    private let entries: [PlaybackReference]
    private let index: Int?
    private let setlistID: Int64?
    private let occurrenceIDs: [Int64]?
    let startPage: Int?

    init?(_ playback: PlaybackQueue<Score>, startPage: Int?) {
        guard let current = PlaybackReference(playback.current) else { return nil }
        id = UUID()
        self.current = current
        self.startPage = startPage
        entries = playback.entries.compactMap { PlaybackReference($0.item, rowID: $0.setlistItemID) }
        guard entries.count == playback.entries.count else { return nil }
        index = playback.index
        setlistID = playback.setlistOrder?.rows.first?.setlistID
        occurrenceIDs = playback.setlistOrder?.rows.compactMap(\.id)
    }

    func resolve(in scores: [Int64: Score], items: [SetlistItem]) -> PlaybackQueue<Score>? {
        guard let score = current.resolve(in: scores) else { return nil }
        guard let index else { return PlaybackQueue([], playing: score) }
        var live: [Int64: SetlistItem] = [:]
        if entries.contains(where: { $0.rowID != nil }) {
            guard let rows = items.occurrences(in: setlistID) else { return nil }
            live = rows
        }
        var rows: [PlaybackQueue<Score>.Entry] = []
        var selected: Int?
        for (offset, ref) in entries.enumerated() {
            if let rowID = ref.rowID, live[rowID]?.scoreID != ref.scoreID { continue }
            guard let item = ref.resolve(in: scores) else { continue }
            if offset == index && item.id == score.id { selected = rows.count }
            rows.append(.init(item: item, setlistItemID: ref.rowID))
        }
        guard let selected else { return nil }
        guard let occurrenceIDs, setlistID != nil else {
            return PlaybackQueue(entries: rows, at: selected)
        }
        // Rehydrate only the original filtered order. A reused score row
        // cannot turn into a placeholder or vice versa. Fetch titles live.
        let scored = Set(entries.compactMap(\.rowID))
        let available = Set(rows.compactMap(\.setlistItemID))
        let displayed = occurrenceIDs.compactMap { id -> SetlistItem? in
            guard let item = live[id] else { return nil }
            if scored.contains(id) { return available.contains(id) ? item : nil }
            return item.scoreID == nil ? item : nil
        }
        guard let id = rows[selected].setlistItemID, let chosen = live[id] else { return nil }
        return PlaybackQueue(setlist: displayed, playing: chosen) { scores[$0] }
    }
}

/// Inactive windows still own their drafts. Keep them in the registry until
/// disconnection, but route global controls only to the latest active window.
@MainActor
final class WindowSessions<Session: AnyObject> {
    private struct Entry {
        weak var session: Session?
        let active: Bool
    }
    private var entries: [Entry] = []
    var all: [Session] { entries.compactMap(\.session) }
    var focused: Session? { entries.last { $0.active && $0.session != nil }?.session }

    // Finishing a page turn can outlive the last active scene. Keep that
    // scene's position authoritative without routing input to an inactive UI.
    private weak var lastActive: Session?
    var readingOwner: Session? { focused ?? lastActive }

    func update(_ session: Session, active: Bool) {
        let previous = readingOwner
        remove(session)
        entries.append(Entry(session: session, active: active))
        lastActive = focused ?? previous
    }

    func conflicts(with owner: Session, editing ids: Set<Int64>, drafts: (Session) -> Set<Int64>) -> Bool {
        !ids.isEmpty && all.contains { $0 !== owner && !ids.isDisjoint(with: drafts($0)) }
    }

    func remove(_ session: Session) {
        entries.removeAll { $0.session == nil || $0.session === session }
        if lastActive === session { lastActive = focused }
    }
}
