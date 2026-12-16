/// Page numbers are display labels. The reader, bookmarks and annotations use zero-based indices.
struct PageNumbering: Equatable, Sendable {
    let first: Int
    let count: Int

    init(first: Int? = nil, count: Int) {
        self.first = Int(Int32(clamping: first ?? 1))
        self.count = max(1, count)
    }

    var frontMatterCount: Int { min(count, max(0, 1 - first)) }
    var previewPage: Int { frontMatterCount < count ? frontMatterCount : 0 }
    var lastLabel: String { label(count - 1) }

    /// Ignore ordinary numbering and custom label schemes we cannot round-trip.
    static func offset(count: Int, labelAt: (Int) -> String?) -> Int? {
        guard count > 0, let first = labelAt(0), first != "1" else { return nil }
        let offset: Int
        if first == "i" {
            let last = labelAt(count - 1).flatMap(Int.init) ?? 0
            guard (0..<count).contains(last) else { return nil }
            offset = last - count + 1
        } else {
            guard let value = Int(first), value > 1 else { return nil }
            offset = value
        }
        let numbering = PageNumbering(first: offset, count: count)
        return (0..<count).allSatisfy { numbering.label($0) == labelAt($0) } ? offset : nil
    }

    func label(_ index: Int) -> String {
        guard index < frontMatterCount else { return String(first + index) }
        var number = index + 1
        var result = ""
        for (value, symbol) in Self.romanDigits where number >= value {
            result += String(repeating: symbol, count: number / value)
            number %= value
        }
        return result
    }

    private static let romanDigits = [
        (1000, "m"), (900, "cm"), (500, "d"), (400, "cd"),
        (100, "c"), (90, "xc"), (50, "l"), (40, "xl"),
        (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i"),
    ]
}
