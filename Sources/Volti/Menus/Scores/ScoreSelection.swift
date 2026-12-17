/// The same score may appear in several Recent sections. Preserve tap order and merge it once.
struct ScoreSelection {
    private var order: [Int64] = []
    private var members: Set<Int64> = []

    var isEmpty: Bool { order.isEmpty }

    func contains(_ id: Int64?) -> Bool { id.map(members.contains) ?? false }

    @discardableResult
    private mutating func insert(_ id: Int64) -> Bool {
        guard members.insert(id).inserted else { return false }
        order.append(id)
        return true
    }

    mutating func toggle(_ id: Int64?) {
        guard let id, !insert(id) else { return }
        members.remove(id)
        order.removeAll { $0 == id }
    }

    mutating func selectAll<Item: Identifiable>(_ items: [Item]) where Item.ID == Int64? {
        self = Self()
        for item in items {
            if let id = item.id { insert(id) }
        }
    }

    mutating func subtract(_ ids: [Int64]) {
        members.subtract(ids)
        order.removeAll { !members.contains($0) }
    }

    /// When rows represent distinct records, an ambiguous or stale selection
    /// must not silently change a batch action into a single-row action.
    func completeSelection<Item: Identifiable>(in visible: [Item]) -> [Item]? where Item.ID == Int64? {
        let chosen = visible.filter { contains($0.id) }
        guard chosen.count == order.count else { return nil }
        let sorted = selected(in: chosen)
        return sorted.count == order.count ? sorted : nil
    }

    func selected<Item: Identifiable>(in visible: [Item]) -> [Item] where Item.ID == Int64? {
        guard !isEmpty else { return [] }
        // Resolve only the selected rows, retaining the last visible copy of a repeated ID.
        var byID: [Int64: Item] = [:]
        byID.reserveCapacity(min(order.count, visible.count))
        for item in visible {
            if let id = item.id, members.contains(id) { byID[id] = item }
        }
        return selected(byID: byID)
    }

    func selected<Item>(byID: [Int64: Item]) -> [Item] {
        order.compactMap { byID[$0] }
    }
}
