import Foundation

/// A bitmap erasure or lasso can leave only one edge of a wide stroke.
/// Recover the middle of the *visible* stripe for editors that discard AP.
struct PDFInkEdge {
    typealias Sample = (location: CGPoint, width: CGFloat)
    static let sampleLimit = 4096
    let paths: [[CGPoint]]
    let width: CGFloat

    /// All coordinates, including the mask, are already in page space. Sweep
    /// across the nib, never across the page or the area of its bounding box.
    static func project(
        _ samples: [Sample], bounds: CGRect,
        intersect: (CGPoint, CGPoint) -> [(CGPoint, CGPoint)]
    ) -> Self? {
        var runs: [[CGPoint]] = []
        var active: [(run: Int, offset: ClosedRange<CGFloat>)] = []
        var widths: [CGFloat] = []
        for i in samples.indices {
            let (point, width) = samples[i]
            let radius = width / 2
            guard bounds.insetBy(dx: -radius, dy: -radius).contains(point) else {
                active.removeAll()
                continue
            }
            let from = samples[max(i - 1, 0)].location
            let to = samples[min(i + 1, samples.count - 1)].location
            var x = from.y - to.y, y = to.x - from.x
            if x == 0 && y == 0 {
                // A dot has no tangent. Cross it towards the surviving mask.
                x = bounds.midX - point.x
                y = bounds.midY - point.y
                if x == 0 && y == 0 { x = 1 }
            }
            let length: CGFloat = hypot(x, y)
            x /= length
            y /= length
            let a = CGPoint(x: point.x - x * radius, y: point.y - y * radius)
            let b = CGPoint(x: point.x + x * radius, y: point.y + y * radius)
            var next: [(run: Int, offset: ClosedRange<CGFloat>)] = []
            for (start, end) in intersect(a, b) {
                let thickness: CGFloat = hypot(end.x - start.x, end.y - start.y)
                guard thickness > 0.001 else { continue }
                let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                let distance = (mid.x - point.x) * x + (mid.y - point.y) * y
                let offset: ClosedRange<CGFloat> = (distance - thickness / 2)...(distance + thickness / 2)
                let run: Int
                if let match = active.firstIndex(where: { $0.offset.overlaps(offset) }) {
                    run = active.remove(at: match).run
                } else {
                    run = runs.count
                    runs.append([])
                }
                runs[run].append(mid)
                widths.append(thickness)
                next.append((run, offset))
            }
            // No section at this sample ends the run. Never bridge a gap.
            active = next
        }
        guard !widths.isEmpty else { return nil }
        // A taper at either end should not thin the entire stripe.
        return Self(paths: runs, width: widths.sorted()[widths.count / 2])
    }
}
