import Foundation

/// The end markers and thumb use the same track, including on scores with more pages than dots.
struct SeekBarLayout {
    let pages: Int
    let markers: Int
    let inset: CGFloat
    let length: CGFloat

    private let rightToLeft: Bool
    private let subdivisions: Int

    init(width: CGFloat, pages: Int, rightToLeft: Bool = false, fullWidth: Bool = false) {
        self.rightToLeft = rightToLeft
        self.pages = max(2, pages)
        length = max(1, fullWidth ? width - 41 : min(width - 41, CGFloat(self.pages) * 44 - 31))
        // In full width, fill short tracks with evenly spaced lighter dots
        // between the page markers. The thumb still snaps to actual pages.
        subdivisions = fullWidth ? max(1, Int(length / (44 * CGFloat(self.pages - 1)))) : 1
        markers = min((self.pages - 1) * subdivisions + 1, max(2, Int(width / 25)))
        inset = (width - length) / 2
    }

    private func offset(_ index: Int, count: Int) -> Int {
        rightToLeft ? count - 1 - index : index
    }

    private func x(_ index: Int, count: Int) -> CGFloat {
        inset + length * CGFloat(offset(index, count: count)) / CGFloat(count - 1)
    }

    func isMinor(_ index: Int, itemPages: Range<Int>? = nil) -> Bool {
        guard index.isMultiple(of: subdivisions) else { return true }
        guard let itemPages else { return false }
        return !itemPages.contains(page(at: markerX(index)))
    }
    func markerX(_ index: Int) -> CGFloat { x(index, count: markers) }
    func thumbX(_ page: Int) -> CGFloat { x(page, count: pages) }
    func clamped(_ x: CGFloat) -> CGFloat { min(inset + length, max(inset, x)) }

    func page(at x: CGFloat) -> Int {
        let index = Int(((clamped(x) - inset) / length * CGFloat(pages - 1)).rounded())
        return offset(index, count: pages)
    }
}
