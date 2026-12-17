import Foundation

struct ShapeStroke: Sendable {
    let points: [CGPoint]
    let diameter: CGFloat
}

/// One clipped pen stroke keeps a solid shape editable with the ordinary ink
/// tools. Its local coordinate system keeps the pen diameter independent of
/// the size of the page, even when a rectangle covers most of a sheet.
struct ShapeFill: Sendable {
    enum Kind: UInt32, Sendable {
        case rectangle = 0x4f534652
        case ellipse = 0x4f534645

        /// PencilKit stores a flattened contour at hundredth-point precision.
        /// Compare every vertex in order so a cut through an otherwise intact
        /// bounding box can never be filled back in by an external PDF editor.
        func matchesSavedContour(_ points: [CGPoint], in box: CGRect) -> Bool {
            let expected: [CGPoint]
            switch self {
            case .rectangle:
                guard points.count == 4 else { return false }
                expected = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                            CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            case .ellipse:
                guard points.count == Self.oval.count else { return false }
                expected = Self.oval.map { CGPoint(x: box.midX + $0.x * box.width / 2,
                                                  y: box.midY + $0.y * box.height / 2) }
            }
            func matches(_ point: CGPoint, _ index: Int) -> Bool {
                // Rounding affects both curve controls and sampled vertices.
                abs(point.x - expected[index].x) <= 0.021 && abs(point.y - expected[index].y) <= 0.021
            }
            guard let first = points.firstIndex(where: { matches($0, 0) }) else { return false }
            return [1, -1].contains { step in
                points.indices.allSatisfy { i in matches(points[(first + step * i + points.count) % points.count], i) }
            }
        }

        // The saved path samples the four cubic arcs of CGPath(ellipseIn:)
        // eight times each. Linear angles would put the vertices elsewhere.
        private static let oval: [CGPoint] = {
            let k = CGFloat(4) * (CGFloat(2).squareRoot() - 1) / 3
            func coordinate(_ t: CGFloat) -> CGFloat {
                let u = 1 - t
                return 3 * u * u * t * k + 3 * u * t * t + t * t * t
            }
            return (0..<32).map { i in
                let t = CGFloat(i % 8) / 8
                let x = coordinate(t), y = coordinate(1 - t)
                switch i / 8 {
                case 0: return CGPoint(x: x, y: -y)
                case 1: return CGPoint(x: y, y: x)
                case 2: return CGPoint(x: -x, y: y)
                default: return CGPoint(x: -y, y: -x)
                }
            }
        }()
    }

    static let thickness: CGFloat = 32
    static let diameter: CGFloat = 40
    let kind: Kind
    let bounds: CGRect

    init?(shape: AnnotationShape, from start: CGPoint, to end: CGPoint) {
        switch shape {
        case .ellipse: kind = .ellipse
        case .rectangle: kind = .rectangle
        default: return nil
        }
        guard start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return nil }
        bounds = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                        width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard bounds.width.isFinite, bounds.height.isFinite, min(bounds.width, bounds.height) >= 0.25 else { return nil }
    }

    var scale: CGFloat { min(bounds.width, bounds.height) / Self.thickness }
    var localBounds: CGRect {
        let length = max(bounds.width, bounds.height) / scale
        return bounds.width >= bounds.height
            ? CGRect(x: 0, y: 0, width: length, height: Self.thickness)
            : CGRect(x: 0, y: 0, width: Self.thickness, height: length)
    }

    /// A seed only identifies a candidate. Require the actual straight nib to
    /// cover its local box before treating any mask as painted paper.
    static func coveredBox(from a: CGPoint, to b: CGPoint, pointSize: CGSize) -> CGRect? {
        let nib = BrushSize.pointSize(forDiameter: diameter)
        guard pointSize.width == nib, pointSize.height == nib else { return nil }
        let mid = thickness / 2
        if a.x == 0, a.y == mid, b.y == mid, b.x.isFinite, b.x >= thickness - 0.001 {
            return CGRect(x: 0, y: 0, width: b.x, height: thickness)
        }
        if a.x == mid, a.y == 0, b.x == mid, b.y.isFinite, b.y >= thickness - 0.001 {
            return CGRect(x: 0, y: 0, width: thickness, height: b.y)
        }
        return nil
    }

    var centreLine: [CGPoint] {
        let box = localBounds
        if box.width >= box.height {
            return [CGPoint(x: 0, y: box.midY), CGPoint(x: box.width, y: box.midY)]
        }
        return [CGPoint(x: box.midX, y: 0), CGPoint(x: box.midX, y: box.height)]
    }
}

#if canImport(CoreGraphics)
import CoreGraphics

extension ShapeFill.Kind {
    func path(in rect: CGRect) -> CGPath {
        switch self {
        case .rectangle: CGPath(rect: rect, transform: nil)
        case .ellipse: CGPath(ellipseIn: rect, transform: nil)
        }
    }
}
#endif

/// Drag-to-draw shapes offered by the shape preset's popover, in forScore's order.
enum AnnotationShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case arc, parenthesis, bracketRight, bracketLeft, angleUp, angleDown, line, arrow, ellipse, staff, repeatBar, rectangle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arc: "Arc Above"
        case .parenthesis: "Arc Below"
        case .bracketRight: "Bracket Above"
        case .bracketLeft: "Bracket Below"
        case .angleUp: "Crescendo"
        case .angleDown: "Diminuendo"
        case .line: "Line"
        case .arrow: "Arrow"
        case .ellipse: "Ellipse"
        case .staff: "Staff"
        case .repeatBar: "Repeat Bar"
        case .rectangle: "Rectangle"
        }
    }

    // Diameter in page units. The shape dial is finer than the brush dial.
    private static let minimum = 0.2
    private static let step = 0.05
    static let defaultWidth = width(22)

    static func width(_ setting: Double) -> Double {
        minimum + step * BrushSize.clamped(setting)
    }

    static func value(forWidth width: Double) -> Double {
        BrushSize.clamped((width - minimum) / step)
    }

    /// Keep disconnected components separate for the preview and native ink.
    func strokes(from start: CGPoint, to end: CGPoint, diameter: CGFloat = Self.defaultWidth,
                 staffLines: Int = 5, repeatStaves: [ClosedRange<CGFloat>] = []) -> [ShapeStroke] {
        guard start != end, diameter.isFinite, diameter > 0,
              start.x.isFinite, start.y.isFinite, end.x.isFinite, end.y.isFinite else { return [] }
        switch self {
        case .staff:
            return Self.staffStrokes(from: start, to: end, diameter: diameter, lines: staffLines)
        case .repeatBar:
            // At 22% the full mark is 16 page units wide, split 4:3:1:3:3.
            let part = (16.0 / 14) * (diameter / Self.defaultWidth)
            return Self.barStrokes(from: start, to: end, part: part, staves: repeatStaves)
        default:
            let points = outline(from: start, to: end, diameter: diameter)
            return points.isEmpty ? [] : [ShapeStroke(points: points, diameter: diameter)]
        }
    }

    private static func staffStrokes(from start: CGPoint, to end: CGPoint, diameter: CGFloat,
                                     lines: Int) -> [ShapeStroke] {
        func line(_ a: CGPoint, _ b: CGPoint) -> ShapeStroke {
            ShapeStroke(points: densify([a, b]), diameter: diameter)
        }
        guard start.x != end.x, start.y != end.y else { return [line(start, end)] }
        let left = min(start.x, end.x), right = max(start.x, end.x)
        let top = min(start.y, end.y), bottom = max(start.y, end.y)
        let spaces = min(12, max(3, lines)) - 1
        var strokes = (0...spaces).map { index in
            let y = top + (bottom - top) * CGFloat(index) / CGFloat(spaces)
            return line(CGPoint(x: left, y: y), CGPoint(x: right, y: y))
        }
        for x in [left, right] {
            strokes.append(line(CGPoint(x: x, y: top), CGPoint(x: x, y: bottom)))
        }
        return strokes
    }

    private static func barStrokes(from start: CGPoint, to end: CGPoint, part: CGFloat,
                                   staves: [ClosedRange<CGFloat>] = []) -> [ShapeStroke] {
        // Both stripes span the entire group. Only the dots repeat on each staff.
        let spans = staves.isEmpty ? [min(start.y, end.y)...max(start.y, end.y)] : staves
        let top = spans[0].lowerBound, height = spans[spans.count - 1].upperBound - top
        guard height > 0 else { return [] }
        let unit = min(part, height / 12) // Keep both dots distinct on short drags.
        let direction: CGFloat = end.x < start.x ? 1 : -1
        func stripe(at offset: CGFloat, width: CGFloat) -> ShapeStroke {
            let x = end.x + direction * offset * unit
            let diameter = width * unit
            // Inset by the radius so the round caps stop on the drag bounds.
            let a = CGPoint(x: x, y: top + diameter / 2)
            let b = CGPoint(x: x, y: top + height - diameter / 2)
            return ShapeStroke(points: densify([a, b]), diameter: diameter)
        }
        func dot(at y: CGFloat) -> ShapeStroke {
            let x = end.x + direction * 12.5 * unit
            // A nonzero segment gives both renderers a pair of round caps.
            let epsilon = min(0.001, unit / 100)
            return ShapeStroke(points: [CGPoint(x: x - epsilon, y: y), CGPoint(x: x + epsilon, y: y)],
                               diameter: 3 * unit)
        }
        var strokes = [stripe(at: 2, width: 4), stripe(at: 7.5, width: 1)]
        for span in spans {
            let eighth = (span.upperBound - span.lowerBound) / 8
            strokes.append(dot(at: span.lowerBound + 3 * eighth))
            strokes.append(dot(at: span.lowerBound + 5 * eighth))
        }
        return strokes
    }

    /// The saved case names date from the first palette. Construct the same
    /// page-space path for the preview and the editable PencilKit stroke.
    func outline(from start: CGPoint, to end: CGPoint, diameter: CGFloat = Self.defaultWidth) -> [CGPoint] {
        let dx = end.x - start.x, dy = end.y - start.y
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(dx), height: abs(dy))
        switch self {
        case .arc, .parenthesis:
            let rise = min(23.2, max(11.6, rect.width * 0.059))
            return Self.arcPoints(from: start, to: end, rise: self == .arc ? rise : -rise)
        case .bracketRight, .bracketLeft:
            return Self.bracket(from: start, to: end, height: self == .bracketRight ? -13 : 13)
        case .angleUp, .angleDown:
            let (left, right) = start.x <= end.x ? (start, end) : (end, start)
            return Self.hairpin(closed: self == .angleUp ? left : right,
                                openX: self == .angleUp ? right.x : left.x, spread: rect.height)
        case .line:
            return Self.densify([start, end])
        case .arrow:
            return Self.arrowPoints(from: start, to: end, diameter: diameter, length: 10, breadth: 12)
        case .staff, .repeatBar:
            return [] // No single connected outline. Use strokes(from:to:diameter:staffLines:).
        case .ellipse:
            let steps = 72
            return (0...steps).map { index in
                let theta = 2 * CGFloat.pi * CGFloat(index) / CGFloat(steps)
                return CGPoint(x: rect.midX + rect.width / 2 * cos(theta), y: rect.midY + rect.height / 2 * sin(theta))
            }
        case .rectangle:
            return Self.densify([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)])
        }
    }

    func glyphStrokes(in size: CGSize, lineWidth: CGFloat) -> [ShapeStroke] {
        guard size.width > 4, size.height > 4, lineWidth > 0 else { return [] }
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        let span = min(size.width - 4, size.height * 1.5)
        switch self {
        case .staff:
            let a = CGPoint(x: mid.x - span / 2, y: mid.y - span / 6)
            let b = CGPoint(x: mid.x + span / 2, y: mid.y + span / 6)
            return strokes(from: a, to: b, diameter: lineWidth)
        case .repeatBar:
            let edge = CGPoint(x: mid.x + span / 2, y: mid.y)
            return Self.barStrokes(from: edge.offsetY(-span / 4), to: edge.offsetY(span / 4), part: lineWidth)
        default:
            return [ShapeStroke(points: glyphOutline(in: size), diameter: lineWidth)]
        }
    }

    /// The icons exaggerate the curvature and openings to stay legible.
    func glyphOutline(in size: CGSize) -> [CGPoint] {
        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
        let span = min(size.width - 4, size.height * 1.5)
        let start = CGPoint(x: mid.x - span / 2, y: mid.y - span / 8)
        let end = CGPoint(x: mid.x + span / 2, y: mid.y + span / 8)
        switch self {
        case .arc, .parenthesis:
            let rise = (self == .arc ? 1 : -1) * span * 0.20
            return Self.arcPoints(from: start.offsetY(rise / 2), to: end.offsetY(rise / 2), rise: rise)
        case .bracketRight, .bracketLeft:
            return Self.bracket(from: start, to: end, height: (self == .bracketRight ? -1 : 1) * span / 5)
        case .angleUp, .angleDown:
            let closed = CGPoint(x: self == .angleUp ? start.x : end.x, y: mid.y)
            return Self.hairpin(closed: closed, openX: self == .angleUp ? end.x : start.x, spread: span / 4)
        case .arrow:
            return Self.arrowPoints(from: start, to: end, diameter: 0.5, length: span / 5, breadth: span / 5)
        case .line:
            return [start, end]
        case .staff, .repeatBar:
            return [] // Use glyphStrokes(in:lineWidth:) for disconnected components.
        case .ellipse, .rectangle:
            return outline(from: CGPoint(x: 2, y: 2), to: CGPoint(x: size.width - 2, y: size.height - 2))
        }
    }

    private static func hairpin(closed: CGPoint, openX: CGFloat, spread: CGFloat) -> [CGPoint] {
        let open = CGPoint(x: openX, y: closed.y)
        return densify([open.offsetY(-spread), closed, open.offsetY(spread)])
    }

    private static func bracket(from start: CGPoint, to end: CGPoint, height: CGFloat) -> [CGPoint] {
        densify([start.offsetY(-height / 2), start.offsetY(height / 2),
                 end.offsetY(height / 2), end.offsetY(-height / 2)])
    }

    /// Cubic with control points one eighth of the way in from either end.
    private static func arcPoints(from start: CGPoint, to end: CGPoint, rise: CGFloat) -> [CGPoint] {
        let samples = 64
        return (0...samples).map { index in
            let t = CGFloat(index) / CGFloat(samples)
            let u = 1 - t
            let along = t * t * t + 3 * t * u * (u + 7 * t) / 8
            return CGPoint(x: start.x + (end.x - start.x) * along,
                           y: start.y + (end.y - start.y) * along - 4 * rise * t * u)
        }
    }

    /// PencilKit and editable PDF ink both store centre lines. Sweep the
    /// triangle with the same pen as the shaft so it stays one editable stroke.
    private static func arrowPoints(from start: CGPoint, to end: CGPoint, diameter: CGFloat,
                                    length: CGFloat, breadth: CGFloat) -> [CGPoint] {
        let dx = end.x - start.x, dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return [] }
        let radius = max(0.1, diameter / 2)
        let depth = min(length, distance) - 2 * radius
        let half = breadth / 2 - radius
        guard depth > 0, half > 0 else { return densify([start, end]) }
        func point(_ t: CGFloat, _ side: CGFloat) -> CGPoint {
            let inset = radius + depth * t
            let offset = side * half * t
            return CGPoint(x: end.x - (dx * inset + dy * offset) / distance,
                           y: end.y - (dy * inset - dx * offset) / distance)
        }
        var path = densify([start, point(1, 0)])
        let steps = Int(ceil(depth / radius))
        for index in 0..<steps {
            let t = 1 - CGFloat(index) / CGFloat(steps)
            let side: CGFloat = index.isMultiple(of: 2) ? 1 : -1
            // Repeated vertices keep the spline from rounding off the edges.
            for vertex in [point(t, side), point(t, -side)] {
                path.append(contentsOf: repeatElement(vertex, count: 3))
            }
        }
        path.append(point(0, 0))
        return path
    }

    private static func densify(_ corners: [CGPoint], spacing: CGFloat = 3) -> [CGPoint] {
        guard var previous = corners.first else { return [] }
        var points = [previous]
        for corner in corners.dropFirst() {
            let steps = max(1, Int(hypot(corner.x - previous.x, corner.y - previous.y) / spacing))
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps)
                points.append(CGPoint(x: previous.x + (corner.x - previous.x) * t, y: previous.y + (corner.y - previous.y) * t))
            }
            previous = corner
        }
        return points
    }
}

private extension CGPoint {
    func offsetY(_ dy: CGFloat) -> CGPoint { CGPoint(x: x, y: y + dy) }
}
