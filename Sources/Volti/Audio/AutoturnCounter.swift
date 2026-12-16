struct AutoturnCounter {
    enum Event { case halfway, advance }
    private var elapsed = 0

    mutating func reset() { elapsed = 0 }

    mutating func beat(limit: Int) -> Event? {
        guard limit > 0 else { return nil }
        elapsed += 1
        if elapsed >= limit {
            reset()
            return .advance
        }
        return elapsed == (limit + 1) / 2 ? .halfway : nil
    }
}
