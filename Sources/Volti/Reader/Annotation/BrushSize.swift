import Foundation

/// The percentage on the brush dial and the stroke on a 1024 pt sheet are
/// different units. Even the smallest setting leaves a visible hairline.
enum BrushSize {
    static let range = 0.0...100.0
    private static let minimum = 0.92
    private static let step = 0.26

    static func width(_ value: Double) -> Double {
        minimum + step * clamped(value)
    }

    static func value(for width: Double) -> Double {
        clamped((width - minimum) / step)
    }

    static func previewWidth(_ value: Double) -> Double {
        1 + clamped(value) * 0.19
    }

    /// The percentage dial spans a nonzero range of stamp boxes in page
    /// units. Previously placed stamps already have an absolute size.
    static func stampWidth(_ percentage: Double) -> Double {
        20 + 0.75 * clamped(percentage)
    }

    // The two quadratic arcs span 140 pt. Their peaks are halfway to
    // the control points, moving inward as the preview stroke thickens.
    struct Preview {
        let start, firstControl, centre, secondControl, end: CGPoint
        let lineWidth: CGFloat

        init(value: Double, in size: CGSize) {
            lineWidth = BrushSize.previewWidth(value)
            let x = size.width / 2, y = size.height / 2
            let offset = y - lineWidth / 2
            start = CGPoint(x: x - 70, y: y)
            firstControl = CGPoint(x: x - 35, y: y - offset)
            centre = CGPoint(x: x, y: y)
            secondControl = CGPoint(x: x + 35, y: y + offset)
            end = CGPoint(x: x + 70, y: y)
        }
    }

    // PencilKit pen and monoline control points include a two-point margin
    // around the radius. PKInkingTool.width is a different, tool-specific unit.
    static func pointSize(forDiameter width: CGFloat) -> CGFloat {
        2 + width / 2
    }

    static func diameter(forPointSize size: CGFloat) -> CGFloat {
        max(0, (size - 2) * 2)
    }

    // Both brush and shape dials show integer positions from 0 through 100.
    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }
}
