import Foundation

/// Live queues, saved windows and setlist cursors identify the same library
/// entry. Refresh metadata only if the original PDF generation is available.
struct PlaybackReference: Codable, Hashable, Sendable {
    let scoreID: Int64
    let sha256: String
    let rowID: Int64?
    // Optional so a saved scene from before generation checks still decodes.
    let addedAt: Date?
    let legacyPDFLength: Int64?

    init?(_ score: Score, rowID: Int64? = nil) {
        guard let id = score.id else { return nil }
        self.scoreID = id
        self.sha256 = score.sha256
        self.rowID = rowID
        addedAt = score.addedAt
        legacyPDFLength = score.legacyPDFLength
    }

    func resolve(in scores: [Int64: Score]) -> Score? {
        guard let score = scores[scoreID], score.id == scoreID, score.sha256 == sha256,
              addedAt == nil || addedAt == score.addedAt, legacyPDFLength == score.legacyPDFLength,
              score.deletedAt == nil, score.missingFilename == nil else { return nil }
        return score
    }
}

/// A setlist has two views of one snapshot. The reader turns through every
/// visible occurrence. Only the PDF entries need renderers and preloading.
struct SetlistOrder: Sendable {
    let rows: [SetlistItem]
    private(set) var isManualOrder = true
    fileprivate let positions: [Int64: (row: Int, score: Int?)]

    init(rows: [SetlistItem], entries: [PlaybackQueue<Score>.Entry]) {
        self.rows = rows
        // Both sequences are in display order. Only pauses lack a score entry.
        // Key both offsets by occurrence so repeated scores stay distinct.
        var positions = [Int64: (row: Int, score: Int?)](minimumCapacity: rows.count)
        var scores = entries.indices.makeIterator()
        for (index, row) in rows.enumerated() {
            if index > 0 && rows[index - 1].position >= row.position { isManualOrder = false }
            guard let id = row.id else { continue }
            positions[id] = (index, row.scoreID == nil ? nil : scores.next())
        }
        self.positions = positions
    }
}

struct SetlistPlayback: Sendable {
    private let order: SetlistOrder
    private let entries: [PlaybackQueue<Score>.Entry]
    private var position: Int
    private var current: SetlistItem { order.rows[position] }

    var setlistID: Int64 { current.setlistID }

    /// Moved rows keep their IDs. Only a filtered or differently ordered
    /// selection needs its own sequence of IDs during restoration.
    func savedOrder(itemCount: Int) -> [Int64]? {
        order.isManualOrder && order.rows.count == itemCount ? nil : order.rows.compactMap(\.id)
    }

    var currentSetlistItemID: Int64 { current.id! } // Only persisted rows enter the snapshot.
    var placeholderTitle: String? { current.placeholderTitle }
    var title: String { placeholderTitle ?? scoreQueue?.current.title ?? "" }

    var scoreQueue: PlaybackQueue<Score>? {
        guard let index = order.positions[currentSetlistItemID]?.score else { return nil }
        return PlaybackQueue(entries: entries, at: index, setlistOrder: order)
    }

    init?(setlist rows: [SetlistItem], playing row: SetlistItem, resolve: (Int64) -> Score?) {
        guard let selected = row.id else { return nil }
        var playable: [SetlistItem] = []
        var entries: [PlaybackQueue<Score>.Entry] = []
        var seen: Set<Int64> = []
        for item in rows {
            guard let id = item.id else { continue }
            guard item.setlistID == row.setlistID, seen.insert(id).inserted else { return nil }
            if let scoreID = item.scoreID {
                guard item.placeholderTitle == nil, let score = resolve(scoreID), score.id == scoreID,
                      score.deletedAt == nil, score.missingFilename == nil else { continue }
                entries.append(.init(item: score, setlistItemID: id))
            } else if item.placeholderTitle == nil {
                continue
            }
            playable.append(item)
        }
        self.init(order: SetlistOrder(rows: playable, entries: entries), entries: entries, playing: selected)
        guard highlights(row) else { return nil }
    }

    fileprivate init?(order: SetlistOrder, entries: [PlaybackQueue<Score>.Entry], playing id: Int64) {
        guard let position = order.positions[id]?.row else { return nil }
        self.order = order
        self.entries = entries
        self.position = position
    }

    func highlights(_ row: SetlistItem) -> Bool {
        current.represents(row)
    }

    func moved(by offset: Int) -> Self? {
        guard let next = order.rows.index(position, offsetBy: offset, limitedBy: offset < 0 ? 0 : order.rows.count),
              order.rows.indices.contains(next) else { return nil }
        var copy = self
        copy.position = next
        return copy
    }

    /// Retain the original filtered/sorted order. A removed or replaced
    /// occurrence must not silently become another copy of the same score.
    func refreshed(from scores: [Int64: Score], items: [SetlistItem]) -> Self? {
        guard let live = items.occurrences(in: current.setlistID) else { return nil }
        let visible = order.rows.compactMap { row -> SetlistItem? in
            guard let id = row.id, let item = live[id], row.represents(item) else { return nil }
            return item
        }
        var available: [Int64: Score] = [:]
        for entry in entries {
            if let ref = PlaybackReference(entry.item) { available[ref.scoreID] = ref.resolve(in: scores) }
        }
        return Self(setlist: visible, playing: current) { available[$0] }
    }
}

extension Array where Element == SetlistItem {
    /// A repeated occurrence ID is ambiguous even when both rows point to the same score.
    func occurrences(in setlistID: Int64?) -> [Int64: SetlistItem]? {
        var live: [Int64: SetlistItem] = [:]
        for item in self where setlistID == nil || item.setlistID == setlistID {
            if let id = item.id, live.updateValue(item, forKey: id) != nil { return nil }
        }
        return live
    }
}

private extension SetlistItem {
    func represents(_ other: Self) -> Bool {
        id == other.id && setlistID == other.setlistID && scoreID == other.scoreID && placeholderTitle == other.placeholderTitle
    }
}

extension PlaybackQueue where Item == Score {
    init?(setlist rows: [SetlistItem], playing row: SetlistItem, resolve: (Int64) -> Score?) {
        guard let queue = SetlistPlayback(setlist: rows, playing: row, resolve: resolve)?.scoreQueue else { return nil }
        self = queue
    }

    var setlistPlayback: SetlistPlayback? {
        guard let setlistOrder, let id = currentSetlistItemID else { return nil }
        return SetlistPlayback(order: setlistOrder, entries: entries, playing: id)
    }

    /// A score link may reuse the active queue. Keep the current occurrence if
    /// the link names the already-open score, even if earlier rows went missing.
    func refreshed(playing score: Score, from scores: [Int64: Score],
                   visibleItems: Set<Int64>? = nil) -> Self? {
        if let visibleItems, let currentSetlistItemID, !visibleItems.contains(currentSetlistItemID) { return nil }
        var refreshed: [Entry] = []
        var selected: Int?
        for (position, entry) in entries.enumerated() {
            if let visibleItems, let id = entry.setlistItemID, !visibleItems.contains(id) { continue }
            guard let item = PlaybackReference(entry.item)?.resolve(in: scores) else { continue }
            if item.id == score.id, selected == nil || position == index { selected = refreshed.count }
            refreshed.append(Entry(item: item, setlistItemID: entry.setlistItemID))
        }
        guard let selected else { return nil }
        let order = setlistOrder.map { order in
            let ids = Set(refreshed.compactMap(\.setlistItemID))
            let rows = order.rows.filter { row in
                guard let id = row.id else { return false }
                return row.scoreID == nil ? visibleItems?.contains(id) ?? true : ids.contains(id)
            }
            return SetlistOrder(rows: rows, entries: refreshed)
        }
        return Self(entries: refreshed, at: selected, setlistOrder: order)
    }
}
