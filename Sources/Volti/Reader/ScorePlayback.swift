extension PlaybackQueue where Item == Score {
    /// Use the visible rows supplied by the caller, skipping placeholders and
    /// unavailable scores together with their respective row IDs.
    init?(setlist rows: [SetlistItem], playing row: SetlistItem, resolve: (Int64) -> Score?) {
        guard let selected = row.id else { return nil }
        let entries = rows.compactMap { row -> Entry? in
            guard let id = row.id, let scoreID = row.scoreID, let score = resolve(scoreID) else { return nil }
            return Entry(item: score, setlistItemID: id)
        }
        guard let index = entries.firstIndex(where: { $0.setlistItemID == selected && $0.item.id == row.scoreID })
        else { return nil }
        self.init(entries: entries, at: index)
    }

    /// A score link may reuse the active queue. Keep the current occurrence if
    /// the link names the already-open score, even if earlier rows went missing.
    func refreshed(playing score: Score, from scores: [Int64: Score]) -> Self? {
        var refreshed: [Entry] = []
        var selected: Int?
        for (position, entry) in entries.enumerated() {
            guard let id = entry.item.id, let item = scores[id], item.sha256 == entry.item.sha256 else { continue }
            if id == score.id, selected == nil || position == index { selected = refreshed.count }
            refreshed.append(Entry(item: item, setlistItemID: entry.setlistItemID))
        }
        guard let selected else { return nil }
        return Self(entries: refreshed, at: selected)
    }
}
