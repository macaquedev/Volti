import CoreGraphics
import Foundation

/// Drag-to-draw shapes offered by the shape preset's popover, in forScore's order.
enum AnnotationShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case arc, parenthesis, bracketRight, bracketLeft, angleUp, angleDown, line, arrow, ellipse, rectangle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arc: "Arc"
        case .parenthesis: "Parenthesis"
        case .bracketRight: "Right Bracket"
        case .bracketLeft: "Left Bracket"
        case .angleUp: "Angle Up"
        case .angleDown: "Angle Down"
        case .line: "Line"
        case .arrow: "Arrow"
        case .ellipse: "Ellipse"
        case .rectangle: "Rectangle"
        }
    }

    var isTapered: Bool { self == .arc }

    /// Points of the shape for a drag from `start` to `end`, dense enough that a spline stays on the outline.
    func outline(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch self {
        case .arc:
            return Self.sample(Self.arcControl(from: start, to: end), from: start, to: end)
        case .parenthesis:
            let top = CGPoint(x: rect.maxX, y: rect.minY), bottom = CGPoint(x: rect.maxX, y: rect.maxY)
            return Self.sample(CGPoint(x: rect.minX - rect.width * 0.3, y: rect.midY), from: top, to: bottom)
        case .bracketRight:
            return Self.densify([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)])
        case .bracketLeft:
            return Self.densify([CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)])
        case .angleUp:
            return Self.densify([CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)])
        case .angleDown:
            return Self.densify([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)])
        case .line:
            return Self.densify([start, end])
        case .arrow:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let head = max(10, min(40, hypot(end.x - start.x, end.y - start.y) * 0.25))
            func wing(_ offset: CGFloat) -> CGPoint {
                CGPoint(x: end.x - head * cos(angle + offset), y: end.y - head * sin(angle + offset))
            }
            return Self.densify([start, end, wing(0.45), end, wing(-0.45)])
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

    /// The outline fitted into a small box for lists and the toolbar.
    func glyphOutline(in size: CGSize) -> [CGPoint] {
        let inset: CGFloat = 2
        let box = CGRect(x: inset, y: inset, width: size.width - 2 * inset, height: size.height - 2 * inset)
        switch self {
        case .arc: return outline(from: CGPoint(x: box.minX, y: box.maxY), to: CGPoint(x: box.maxX, y: box.maxY))
        case .line, .arrow: return outline(from: CGPoint(x: box.minX, y: box.maxY), to: CGPoint(x: box.maxX, y: box.minY))
        case .parenthesis: return outline(from: CGPoint(x: box.midX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY))
        default: return outline(from: CGPoint(x: box.minX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY))
        }
    }

    static func arcControl(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let dx = end.x - start.x, dy = end.y - start.y
        let length = max(1, hypot(dx, dy))
        var normal = CGPoint(x: dy / length, y: -dx / length)
        if normal.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
        let bulge = length * 0.3
        return CGPoint(x: mid.x + normal.x * bulge, y: mid.y + normal.y * bulge)
    }

    private static func sample(_ control: CGPoint, from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let samples = 32
        return (0...samples).map { index in
            let t = CGFloat(index) / CGFloat(samples)
            return CGPoint(
                x: (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x,
                y: (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y)
        }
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
