import Foundation

enum VariableWidth: String, CaseIterable {
    case off, low, medium, high

    var title: String { rawValue.capitalized }

    /// Measured on a 1024 pt sheet. Medium and High produced the same
    /// widths for fingers at all eight sampled speeds on both pens.
    func diameter(_ base: CGFloat, speed: CGFloat) -> CGFloat {
        guard speed.isFinite, speed > 0 else { return base }
        switch self {
        case .off: return base
        case .low: return base + min(base / 4, speed * 0.0005)
        case .medium, .high: return base + min(base, speed * 0.00105)
        }
    }
}

/// Timed samples in page coordinates. Only the editor preview and the
/// PencilKit adapter need to know the current scale of the page.
struct FingerStroke {
    struct Sample {
        let point: CGPoint
        let time: TimeInterval
        let diameter: CGFloat
    }

    let width: CGFloat
    let variation: VariableWidth
    private let start: TimeInterval
    private(set) var samples: [Sample] = []

    init(width: CGFloat, variation: VariableWidth, start: TimeInterval) {
        // The 3%, 28% and 59% brushes leave 1.5, 8 and 16 pt resting
        // marks on a 1024 pt sheet. Remove the brush dial's 0.2 pt
        // allowance before converting to fixed page coordinates.
        self.width = max(0.7, width - 0.2) * AnnotationSpace.width / 1024
        self.variation = variation
        self.start = start
    }

    mutating func add(_ point: CGPoint, at timestamp: TimeInterval) {
        guard point.x.isFinite, point.y.isFinite, timestamp.isFinite else { return }
        let time = timestamp - start
        guard time.isFinite, time >= 0 else { return }
        var diameter = width
        if let last = samples.last {
            guard time > last.time, point != last.point else { return }
            let speed = hypot(point.x - last.point.x, point.y - last.point.y) / (time - last.time)
            diameter = variation.diameter(width, speed: speed)
        }
        samples.append(Sample(point: point, time: time, diameter: diameter))
    }

    mutating func finish() {
        guard let end = samples.last else { return }
        if samples.count == 1 {
            // A pair of coincident samples survives PDF export but PencilKit
            // draws no pixels. Centre a subpixel segment on the tap instead.
            let offset: CGFloat = 0.1
            samples[0] = Sample(point: CGPoint(x: end.point.x - offset, y: end.point.y),
                                time: end.time, diameter: width)
            samples.append(Sample(point: CGPoint(x: end.point.x + offset, y: end.point.y),
                                  time: end.time + 0.001, diameter: width))
            return
        }
        // Give a tap a round cap and bring the pen back to its resting
        // width at release without moving either endpoint.
        samples.append(Sample(point: end.point, time: end.time + 0.001, diameter: width))
    }
}
