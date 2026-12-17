import Foundation

/// Keep the endpoints readable in a compact picker while every intervening
/// section remains reachable by dragging through the dots.
struct AlphabetIndexLayout {
    static func isVisible(sectionCount: Int, dots: Bool, searching: Bool) -> Bool {
        dots ? sectionCount > 1 : !searching && sectionCount > 5
    }

    let letters: [String]
    let count: Int
    private let leading: Int

    init(_ letters: [String], capacity: Int? = nil) {
        self.letters = letters
        leading = letters.first == "#" ? 1 : 0
        let limit = max(3, (capacity ?? letters.count) - leading)
        // After an optional #, alternate letter / dot / letter and end on a letter.
        count = letters.count <= limit + leading ? letters.count : leading + limit - (limit.isMultiple(of: 2) ? 1 : 0)
    }

    func label(at slot: Int, dots: Bool = false) -> String {
        if dots { return letters[slot] == "×" ? "×" : "•" }
        if count == letters.count { return letters[slot] }
        if slot >= leading && (slot - leading).isMultiple(of: 2) == false { return "•" }
        return letter(at: CGFloat(slot) + 0.5) ?? ""
    }

    /// Coordinate in units of one displayed row, shared by labels and touch tracking.
    func letter(at row: CGFloat) -> String? {
        guard !letters.isEmpty else { return nil }
        let clamped = min(max(0, row), CGFloat(count))
        if count == letters.count { return letters[min(Int(clamped), count - 1)] }
        if clamped < CGFloat(leading) { return letters.first }
        let fraction = (clamped - CGFloat(leading) - 0.5) / CGFloat(count - leading - 1)
        let offset = Int((fraction * CGFloat(letters.count - leading - 1)).rounded())
        return letters[leading + min(max(0, offset), letters.count - leading - 1)]
    }
}
