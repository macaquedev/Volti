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
