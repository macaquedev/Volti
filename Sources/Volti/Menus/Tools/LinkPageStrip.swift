import Foundation

/// Dots represent physical pages, including when the open score is an Item.
struct LinkPageStrip {
    private let pages: Range<Int>
    let visible: Range<Int>
    let pitch: CGFloat

    init(pages: Range<Int>, page: Int, width: CGFloat) {
        self.pages = pages
        // Keep the sliding window and relative scrubbing for longer scores.
        if pages.count > 4 {
            let first = max(pages.lowerBound, min(page - 1, pages.upperBound - 3))
            visible = first..<(first + 3)
        } else {
            visible = pages
        }
        // Measured center spacing for two, three and four pages.
        let spacing: CGFloat = switch visible.count {
        case 2: 57
        case 3: 50.5
        case 4: 145 / 3
        default: 44
        }
        pitch = min(spacing, max(0, width) / CGFloat(max(1, visible.count)))
    }

    /// A horizontal swipe turns the page unless it starts on the draft marker.
    static func swipeStep(start: CGPoint, translation: CGSize, marker: CGPoint?, diameter: CGFloat) -> Int? {
        guard abs(translation.width) > max(12, abs(translation.height)) else { return nil }
        if let marker, hypot(start.x - marker.x, start.y - marker.y) <= diameter / 2 { return nil }
        return translation.width < 0 ? 1 : -1
    }

    /// Leaving a page discards its draft endpoint, even if we later seek back.
    func seek(to target: Int, page: inout Int, point: inout CGPoint?) {
        guard target != page, pages.contains(target) else { return }
        point = nil
        page = target
    }

    func destination(at x: CGFloat, start: Int, translation: CGFloat) -> Int? {
        guard !visible.isEmpty, pitch > 0 else { return nil }
        if pages.count > 4 && abs(translation) > 12 {
            let target = start + Int((translation / 30).rounded())
            return min(pages.upperBound - 1, max(pages.lowerBound, target))
        }
        if abs(translation) <= 12 && !(0..<(pitch * CGFloat(visible.count))).contains(x) { return nil }
        let index = min(CGFloat(visible.count - 1), max(0, x / pitch))
        return visible.lowerBound + Int(index)
    }
}
