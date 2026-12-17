struct AutoturnCounter {
    enum Event { case halfway, advance }
    private var elapsed = 0

    // A queued beat belongs to the page or count-in that scheduled it.
    private(set) var generation: UInt64 = 0

    mutating func reset() {
        elapsed = 0
        generation &+= 1
    }

    mutating func beat(limit: Int) -> Event? {
        guard limit > 0 else { return nil }
        elapsed += 1
        if elapsed >= limit {
            elapsed = 0
            return .advance
        }
        return elapsed == (limit + 1) / 2 ? .halfway : nil
    }
}
