/// The same score may appear in several Recent sections. Preserve tap order and merge it once.
typealias ScoreSelection = OrderedSelection<Int64>

struct OrderedSelection<Key: Hashable> {
    private(set) var order: [Key] = []
    private var members: Set<Key> = []

    init(_ keys: [Key] = []) {
        for key in keys { insert(key) }
    }

    var isEmpty: Bool { order.isEmpty }

    func contains(_ id: Key?) -> Bool { id.map(members.contains) ?? false }

    @discardableResult
    private mutating func insert(_ id: Key) -> Bool {
        guard members.insert(id).inserted else { return false }
        order.append(id)
        return true
    }

    mutating func toggle(_ id: Key?) {
        guard let id, !insert(id) else { return }
        members.remove(id)
        order.removeAll { $0 == id }
    }

    mutating func selectAll<Item: Identifiable>(_ items: [Item]) where Item.ID == Key? {
        self = Self(items.compactMap(\.id))
    }

    mutating func subtract(_ ids: [Key]) {
        members.subtract(ids)
        order.removeAll { !members.contains($0) }
    }

    /// When rows represent distinct records, an ambiguous or stale selection
    /// must not silently change a batch action into a single-row action.
    func completeSelection<Item: Identifiable>(in visible: [Item]) -> [Item]? where Item.ID == Key? {
        let chosen = visible.filter { contains($0.id) }
        guard chosen.count == order.count else { return nil }
        let sorted = selected(in: chosen)
        return sorted.count == order.count ? sorted : nil
    }

    func selected<Item: Identifiable>(in visible: [Item]) -> [Item] where Item.ID == Key? {
        guard !isEmpty else { return [] }
        // Resolve only the selected rows, retaining the last visible copy of a repeated ID.
        var byID: [Key: Item] = [:]
        byID.reserveCapacity(min(order.count, visible.count))
        for item in visible {
            if let id = item.id, members.contains(id) { byID[id] = item }
        }
        return selected(byID: byID)
    }

    func selected<Item>(byID: [Key: Item]) -> [Item] {
        order.compactMap { byID[$0] }
    }
}
