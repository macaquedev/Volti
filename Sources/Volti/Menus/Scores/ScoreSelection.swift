/// The same score may appear in several Recent sections. Preserve tap order and merge it once.
struct ScoreSelection {
    private var order: [Int64] = []
    private var members: Set<Int64> = []

    func contains(_ id: Int64) -> Bool { members.contains(id) }

    mutating func toggle(_ id: Int64) {
        if members.insert(id).inserted {
            order.append(id)
        } else {
            members.remove(id)
            order.removeAll { $0 == id }
        }
    }

    mutating func selectAll(_ ids: [Int64]) {
        self = Self()
        for id in ids where members.insert(id).inserted { order.append(id) }
    }

    func selected<Item: Identifiable>(in visible: [Item]) -> [Item] where Item.ID == Int64? {
        var byID: [Int64: Item] = [:]
        for item in visible {
            if let id = item.id { byID[id] = item }
        }
        return order.compactMap { byID[$0] }
    }
}
