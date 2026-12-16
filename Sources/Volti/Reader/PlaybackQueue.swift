/// A score can occur more than once. Keep its position through turns, tab copies and Back.
struct PlaybackQueue<Item: Identifiable> {
    let items: [Item]
    let index: Int?

    init(_ items: [Item], playing item: Item, at position: Int? = nil) {
        self.items = items
        if let position, items.indices.contains(position), items[position].id == item.id {
            index = position
        } else {
            index = items.firstIndex { $0.id == item.id }
        }
    }

    func moved(by offset: Int) -> Self? {
        guard let index, items.indices.contains(index + offset) else { return nil }
        return Self(items, playing: items[index + offset], at: index + offset)
    }

    var current: Item? { index.map { items[$0] } }
}
