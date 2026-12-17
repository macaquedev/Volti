import Foundation

enum ScoreListLayout {
    // The expanded title occupies the list's top inset, so .top index jumps
    // always land below the floating segments, even on a resized sidebar.
    static let topInset: CGFloat = 64
    static let pinnedTop: CGFloat = 12
    static let findHeight: CGFloat = 44 + 16

    static func headerOffset(_ offset: CGFloat) -> CGFloat {
        min(max(offset, 0), topInset + findHeight)
    }

    static func pinsSegments(at offset: CGFloat, showingFind: Bool) -> Bool {
        offset >= topInset + (showingFind ? findHeight : 0) - pinnedTop
    }
}

// S2 Newest, Tempo and Grid all show 21 six-point dots, 38 points apart.
enum ScoreDotIndex {
    static let count = 21
    static let pitch: CGFloat = 38

    static func target(at row: CGFloat, itemCount: Int) -> Int? {
        guard itemCount > 0 else { return nil }
        let fraction = min(max((row - 0.5) / CGFloat(count - 1), 0), 1)
        return Int((fraction * CGFloat(itemCount - 1)).rounded())
    }
}
