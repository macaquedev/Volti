import Foundation

/// A bitmap erasure or lasso can leave only one edge of a wide stroke.
/// Recover the middle of the *visible* stripe for editors that discard AP.
struct PDFInkEdge {
    typealias Sample = (location: CGPoint, width: CGFloat)
    static let sampleLimit = 4096
    let paths: [[CGPoint]]
    let width: CGFloat

    /// A straight, monotone nib entirely covers this rectangle even at the
    /// narrowest part of its pressure profile. The allowance covers AP rounding.
    static func rectangularSupport(_ samples: [Sample]) -> (bounds: CGRect, horizontal: Bool)? {
        guard let first = samples.first?.location, let last = samples.last?.location, first != last,
              samples.allSatisfy({ $0.width.isFinite && $0.location.x.isFinite && $0.location.y.isFinite }),
              let width = samples.lazy.map(\.width).min(), width > 0.004 else { return nil }
        let horizontal = first.y == last.y
        guard horizontal || first.x == last.x else { return nil }
        func along(_ point: CGPoint) -> CGFloat { horizontal ? point.x : point.y }
        let increasing = along(last) > along(first)
        guard samples.allSatisfy({ horizontal ? $0.location.y == first.y : $0.location.x == first.x }),
              zip(samples, samples.dropFirst()).allSatisfy({
                  increasing ? along($0.location) < along($1.location) : along($0.location) > along($1.location)
              }) else { return nil }
        let start = min(along(first), along(last)) + 0.002
        let length = abs(along(last) - along(first)) - 0.004
        guard start.isFinite, length.isFinite, length > 0 else { return nil }
        let breadth = width - 0.004
        let bounds = horizontal
            ? CGRect(x: start, y: first.y - breadth / 2, width: length, height: breadth)
            : CGRect(x: first.x - breadth / 2, y: start, width: breadth, height: length)
        return (bounds, horizontal)
    }

    struct RectangularBands: Sendable {
        let regions: [CGRect]
        let horizontal: Bool

        /// Lay parallel tracks inside two independently proven visible bands.
        /// Gaps between tracks cover PDF-coordinate rounding and prevent the
        /// editor from applying opacity twice even if it paints each separately.
        func packed(forScale scale: Double) -> PDFInkEdge? {
            guard regions.count == 2, scale.isFinite, scale > 0 else { return nil }
            let clearance = 0.002 + 0.004 / scale
            let bands = regions.map {
                ($0.insetBy(dx: clearance, dy: clearance), horizontal ? $0.midY : $0.midX)
            }.sorted { $0.1 < $1.1 }
            let lower = bands[0].0, upper = bands[1].0
            guard !lower.isEmpty, !upper.isEmpty,
                  horizontal ? lower.maxY < upper.minY : lower.maxX < upper.minX else { return nil }
            let thicknesses = bands.map { horizontal ? $0.0.height : $0.0.width }
            let width = min(thicknesses[0], thicknesses[1])
            let pitch = width + clearance
            let capacity = thicknesses.map { floor(($0 + clearance) / pitch) }
            guard capacity.allSatisfy({ (1...11).contains($0) }), capacity.reduce(0, +) <= 12,
                  width * scale >= 0.1,
                  zip(thicknesses, capacity).allSatisfy({ $0 - ($1 * pitch - clearance) <= width / 2 })
            else { return nil }
            var paths: [[CGPoint]] = []
            for ((band, centre), count) in zip(bands, capacity) {
                let count = Int(count)
                let start = (horizontal ? band.minX : band.minY) + width / 2
                let end = (horizontal ? band.maxX : band.maxY) - width / 2
                guard end - start > clearance else { return nil }
                let first = centre - CGFloat(count - 1) * pitch / 2
                for lane in 0..<count {
                    let cross = first + CGFloat(lane) * pitch
                    paths.append(horizontal
                        ? [CGPoint(x: start, y: cross), CGPoint(x: end, y: cross)]
                        : [CGPoint(x: cross, y: start), CGPoint(x: cross, y: end)])
                }
            }
            return PDFInkEdge(paths: paths, width: width)
        }
    }

    /// Each continuous centreline range belongs to one connected component.
    /// Leave complex or ambiguous masks on the ordinary single-annotation path.
    static func edgeComponents(
        count: Int, ranges: [ClosedRange<CGFloat>], componentAt: (CGFloat) -> Int?
    ) -> IndexSet {
        guard (2...8).contains(count), ranges.count <= 16 else { return [] }
        var edges = IndexSet(integersIn: 0..<count)
        for range in ranges {
            guard let i = componentAt((range.lowerBound + range.upperBound) / 2) else { return [] }
            edges.remove(i)
            if edges.isEmpty { break }
        }
        return edges
    }

    /// Pair incompatible editable widths with independent mask components.
    /// If any round cap could reach another mask, keep the original combined AP.
    static func separateMasks(_ spans: [[Sample]], widths: [CGFloat], masks: [CGRect]) -> [Int]? {
        guard (2...8).contains(masks.count), masks.count == spans.count, widths.count == spans.count,
              let widest = widths.max(), widths.contains(where: { $0 < widest - 0.001 }) else { return nil }
        var indices: [Int] = []
        for span in spans {
            guard let width = span.lazy.map(\.width).max() else { return nil }
            let radius = width / 2 + 1
            let box = span.reduce(CGRect.null) { $0.union(CGRect(origin: $1.location, size: .zero)) }
                .insetBy(dx: -radius, dy: -radius)
            let matches = masks.indices.filter { masks[$0].intersects(box) }
            guard matches.count == 1, let index = matches.first, !indices.contains(index) else { return nil }
            indices.append(index)
        }
        return indices
    }

    /// Core Graphics may return only the first segment of a long polyline
    /// that is wholly inside the mask. Clip one segment at a time so a
    /// sub-sample gap can still split the ink without losing the rest.
    func clippingSegments(intersect: (CGPoint, CGPoint) -> [(CGPoint, CGPoint)]) -> Self? {
        var clipped: [[CGPoint]] = []
        for path in paths {
            if path.count == 1 {
                clipped.append(path)
                continue
            }
            var run: [CGPoint] = []
            for (a, b) in zip(path, path.dropFirst()) {
                for (start, end) in intersect(a, b) {
                    if let last = run.last, hypot(start.x - last.x, start.y - last.y) > 0.001 {
                        clipped.append(run)
                        run = []
                    }
                    if run.isEmpty { run.append(start) }
                    run.append(end)
                }
            }
            if !run.isEmpty { clipped.append(run) }
        }
        return clipped.isEmpty ? nil : Self(paths: clipped, width: width)
    }

    private static func straightNormal(_ samples: [Sample]) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let dx = last.location.x - first.location.x, dy = last.location.y - first.location.y
        let length = hypot(dx, dy)
        guard first.width > 0, length.isFinite, length > first.width else { return nil }
        let normal = CGPoint(x: -dy / length, y: dx / length)
        func project(_ p: CGPoint) -> CGFloat { p.x * normal.x + p.y * normal.y }
        let centre = project(first.location)
        let tolerance: CGFloat = 0.01
        let straight = samples.allSatisfy {
            abs($0.width - first.width) <= tolerance && abs(project($0.location) - centre) <= tolerance
        }
        return straight ? normal : nil
    }

    /// Subtract the mask from the whole straight stroke in its local coordinates.
    /// A wide, shallow rectangular cut leaves a continuous band and two shoulders.
    /// Keep these together in one InkList so their shared opacity is applied once.
    static func notchedLine(
        _ samples: [Sample], cut: (CGPoint, CGRect) -> [CGPoint]?
    ) -> Self? {
        guard let first = samples.first, let last = samples.last,
              let n = straightNormal(samples) else { return nil }
        func along(_ p: CGPoint) -> CGFloat { p.x * n.y - p.y * n.x }
        let start = along(first.location), end = along(last.location)
        let centre = first.location.x * n.x + first.location.y * n.y
        let diameter = first.width
        let envelope = CGRect(x: start, y: centre, width: end - start, height: 0)
            .insetBy(dx: -diameter / 2, dy: -diameter / 2)
        guard end - start > 4 * diameter,
              zip(samples, samples.dropFirst()).allSatisfy({ along($0.location) <= along($1.location) }),
              let polygon = cut(n, envelope), var previous = polygon.last else { return nil }
        var bounds = CGRect.null
        var twiceArea: CGFloat = 0
        for point in polygon {
            guard point.x.isFinite, point.y.isFinite else { return nil }
            bounds = bounds.union(CGRect(origin: point, size: .zero))
            twiceArea += previous.x * point.y - point.x * previous.y
            previous = point
        }
        // Avoid changing short nicks, clipped ends, cuts through the centre
        // or irregular masks. Allow slight taper at either end of the cut.
        let depth = bounds.height
        let tolerance: CGFloat = 0.01
        let low = abs(bounds.minY - envelope.minY) <= tolerance
        guard low || abs(bounds.maxY - envelope.maxY) <= tolerance,
              depth > tolerance, depth < diameter / 2 - tolerance,
              bounds.width > 2 * diameter, bounds.minX > start + diameter, bounds.maxX < end - diameter,
              abs(bounds.width * depth - abs(twiceArea) / 2) <= depth * depth else { return nil }

        let width = diameter - depth
        let offset = low ? depth / 2 : -depth / 2
        func point(_ x: CGFloat, _ delta: CGFloat) -> CGPoint {
            CGPoint(x: first.location.x + (x - start) * n.y + delta * n.x,
                    y: first.location.y - (x - start) * n.x + delta * n.y)
        }
        // Inset only the two cut ends so their round caps cannot refill the gap.
        return Self(paths: [
            [point(start, offset), point(end, offset)],
            [point(start, -offset), point(bounds.minX - width / 2, -offset)],
            [point(bounds.maxX + width / 2, -offset), point(end, -offset)]
        ], width: width)
    }

    /// Fit the editable border to a shaved straight line. Project the
    /// entire mask for one span so a local notch never narrows the line.
    /// Split spans must share one centreline and matching mask bands.
    static func clippedLines(
        _ spans: [[Sample]], maskExtents: (CGPoint) -> [ClosedRange<CGFloat>]
    ) -> Self? {
        guard (1...8).contains(spans.count), let first = spans[0].first,
              let normal = straightNormal(spans[0]) else { return nil }
        func project(_ p: CGPoint) -> CGFloat { p.x * normal.x + p.y * normal.y }
        let centre = project(first.location)
        let tolerance: CGFloat = 0.01
        let bands = maskExtents(normal)
        guard bands.count == spans.count, let extent = bands.first, extent.contains(centre) else { return nil }
        for other in bands.dropFirst() {
            guard abs(other.lowerBound - extent.lowerBound) <= tolerance,
                  abs(other.upperBound - extent.upperBound) <= tolerance else { return nil }
        }
        for span in spans.dropFirst() {
            guard straightNormal(span) != nil, span.allSatisfy({
                abs($0.width - first.width) <= tolerance && abs(project($0.location) - centre) <= tolerance
            }) else { return nil }
        }
        let low = max(centre - first.width / 2, extent.lowerBound)
        let high = min(centre + first.width / 2, extent.upperBound)
        let width = high - low
        guard width > tolerance, width < first.width - tolerance else { return nil }
        let offset = (low + high) / 2 - centre
        let paths = spans.map { span in
            span.map {
                CGPoint(x: $0.location.x + normal.x * offset, y: $0.location.y + normal.y * offset)
            }
        }
        return Self(paths: paths, width: width)
    }

    /// Only used if the normal sweep missed the entire mask. The minimum
    /// diameter fits inside every rendered segment, including round end caps.
    static func nearestNib(_ samples: [Sample], to bounds: CGRect) -> Sample? {
        guard samples.count > 1 else { return nil }
        let target = CGPoint(x: bounds.midX, y: bounds.midY)
        var nearest: CGPoint?
        var distance = CGFloat.infinity
        var width = CGFloat.infinity
        for (a, b) in zip(samples, samples.dropFirst()) {
            width = min(width, a.width, b.width)
            let dx = b.location.x - a.location.x, dy = b.location.y - a.location.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { continue }
            let dot = (target.x - a.location.x) * dx + (target.y - a.location.y) * dy
            let t = max(0, min(1, dot / lengthSquared))
            let point = CGPoint(x: a.location.x + t * dx, y: a.location.y + t * dy)
            let offset = hypot(point.x - target.x, point.y - target.y)
            if offset < distance {
                nearest = point
                distance = offset
            }
        }
        guard let nearest, bounds.insetBy(dx: -width / 2, dy: -width / 2).contains(nearest) else { return nil }
        return (nearest, width)
    }

    /// Measure the longer axis and its thickness inside the actual clipped
    /// nib. Never infer visible ink from overlapping bounding boxes alone.
    static func isolated(
        bounds: CGRect, intersect: (CGPoint, CGPoint) -> [(CGPoint, CGPoint)]
    ) -> Self? {
        guard !bounds.isEmpty else { return nil }
        func section(horizontal: Bool, through p: CGPoint) -> [(CGPoint, CGPoint)] {
            horizontal
                ? intersect(CGPoint(x: bounds.minX, y: p.y), CGPoint(x: bounds.maxX, y: p.y))
                : intersect(CGPoint(x: p.x, y: bounds.minY), CGPoint(x: p.x, y: bounds.maxY))
        }
        let horizontal = bounds.width >= bounds.height
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        let pieces = section(horizontal: horizontal, through: centre)
        guard pieces.count == 1, let (a, b) = pieces.first else { return nil }
        let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let across = section(horizontal: !horizontal, through: middle)
        guard across.count == 1, let (c, d) = across.first else { return nil }
        let width = 2 * min(hypot(c.x - middle.x, c.y - middle.y), hypot(d.x - middle.x, d.y - middle.y))
        guard width > 0.001, hypot(a.x - b.x, a.y - b.y) > 0.001 else { return nil }
        return Self(paths: [[a, b]], width: width)
    }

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
