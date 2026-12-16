import Foundation

/// The end markers and thumb use the same track, including on scores with more pages than dots.
struct SeekBarLayout {
    let pages: Int
    let markers: Int
    let inset: CGFloat
    let length: CGFloat

    init(width: CGFloat, pages: Int) {
        self.pages = max(2, pages)
        markers = min(self.pages, max(2, Int(width / 25)))
        length = max(1, min(width - 41, CGFloat(self.pages) * 44 - 31))
        inset = (width - length) / 2
    }

    func markerX(_ index: Int) -> CGFloat { inset + length * CGFloat(index) / CGFloat(markers - 1) }
    func thumbX(_ page: Int) -> CGFloat { inset + length * CGFloat(page) / CGFloat(pages - 1) }
    func clamped(_ x: CGFloat) -> CGFloat { min(inset + length, max(inset, x)) }

    func page(at x: CGFloat) -> Int {
        Int(((clamped(x) - inset) / length * CGFloat(pages - 1)).rounded())
    }
}
