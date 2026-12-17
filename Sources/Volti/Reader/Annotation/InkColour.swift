/// Absolute slider positions, shared by preset editing and lasso adjustments.
struct HSBA: Hashable, Sendable {
    var hue: Double
    var saturation: Double
    var brightness: Double
    var opacity: Double = 1

    /// Adjust samples premultiplied ink. Its opacity slider starts full and
    /// scales each original mark, including translucent highlighters.
    var selectionSample: HSBA {
        HSBA(hue: hue, saturation: saturation, brightness: brightness * opacity)
    }

    func applied(toOpacity original: Double) -> HSBA {
        HSBA(hue: hue, saturation: saturation, brightness: brightness, opacity: opacity * original)
    }

    static func dragged(from start: Double, by distance: Double, width: Double) -> Double {
        // The 272 pt lasso rail has 264 pt of travel from touch-down.
        let travel = width - 8
        guard travel > 0, distance.isFinite else { return start }
        return min(1, max(0, start + distance / travel))
    }

    static func fillWidth(for value: Double, width: Double) -> Double {
        // At half value the visible fill ends 1.5 pt short of the rail center.
        min(width, max(0, (width + 3) * value - 3))
    }
}

/// Collect coverage by colour so reversing the order of two strokes does not
/// change which colour the Adjust controls start on.
struct SelectionPalette {
    private var coverage: [HSBA: Double] = [:]
    private(set) var hasPixels = false

    mutating func add(_ colour: HSBA, area: Double) {
        guard area.isFinite, area > 0 else { return }
        coverage[colour.selectionSample, default: 0] += area
    }

    mutating func includePixels(_ sample: HSBA?) {
        hasPixels = true
        if coverage.isEmpty, let sample { add(sample, area: 1) }
    }

    var initial: HSBA {
        // Ignore subpixel differences between strokes of equal length.
        coverage.max { lhs, rhs in
            let a = lhs.value.rounded(), b = rhs.value.rounded()
            if a != b { return a < b }
            let x = lhs.key, y = rhs.key
            return (x.hue, x.saturation, x.brightness, x.opacity) < (y.hue, y.saturation, y.brightness, y.opacity)
        }?.key ?? HSBA(hue: 0.5, saturation: 0.5, brightness: 0.5, opacity: 0.5)
    }

    /// Opening Adjust applies the sampled colour to ink, even before a drag.
    /// A raster patch retains its original colours until an actual adjustment.
    func adjustment(for colour: HSBA) -> HSBA? {
        if hasPixels { return colour == initial ? nil : colour }
        return coverage.isEmpty ? nil : colour
    }
}
