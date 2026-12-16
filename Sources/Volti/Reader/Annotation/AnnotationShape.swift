import Foundation

/// Drag-to-draw shapes offered by the shape preset's popover, in forScore's order.
enum AnnotationShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case arc, parenthesis, bracketRight, bracketLeft, angleUp, angleDown, line, arrow, ellipse, rectangle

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
