/// Snapshot of the playable rows in display order. A setlist item ID is a globally
/// unique database key. Unlike an index or score ID it survives sorting and repeats.
struct PlaybackQueue<Item: Identifiable & Sendable>: Sendable {
    struct Entry: Sendable {
        let item: Item
        let setlistItemID: Int64?
    }

    // Only setlist queues have a parallel display order including pauses.
    // Entries remain score-only for preloading, links and scored navigation.
    let setlistOrder: SetlistOrder?
    let entries: [Entry]
    let index: Int?
    let current: Item

    init(_ items: [Item], playing item: Item, at position: Int? = nil) {
        setlistOrder = nil
        entries = items.map { Entry(item: $0, setlistItemID: nil) }
        current = item
        if let position, items.indices.contains(position), items[position].id == item.id {
            index = position
        } else {
            index = items.firstIndex { $0.id == item.id }
        }
    }

    init?(entries: [Entry], at index: Int, setlistOrder: SetlistOrder? = nil) {
        guard entries.indices.contains(index) else { return nil }
        self.setlistOrder = setlistOrder
        self.entries = entries
        self.index = index
        current = entries[index].item
    }

    func moved(by offset: Int) -> Self? {
        guard let index else { return nil }
        return Self(entries: entries, at: index + offset, setlistOrder: setlistOrder)
    }

    var currentSetlistItemID: Int64? { index.flatMap { entries[$0].setlistItemID } }

    /// An empty flip queue still has a current score, opened from the library.
    func highlights(_ item: Item, setlistItemID: Int64? = nil) -> Bool {
        current.id == item.id && currentSetlistItemID == setlistItemID
    }
}
