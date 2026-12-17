import Foundation

/// An infinite strip in viewport points. Positive angles turn clockwise in UIKit.
struct RulerGeometry: Equatable, Sendable {
    static let thickness: CGFloat = 120
    static let snapDistance: CGFloat = 36
    var center: CGPoint
    var angle: CGFloat

    init(viewport: CGSize) {
        self.init(center: CGPoint(x: viewport.width / 2, y: viewport.height * 0.7), angle: 8 * .pi / 180)
    }

    init(center: CGPoint, angle: CGFloat) {
        self.center = center
        self.angle = angle
    }

    /// Remember a screen-relative position independently of any score or PDF.
    struct Position: Codable, Sendable {
        let x, y, angle: CGFloat

        init?(_ pose: RulerGeometry, in viewport: CGRect) {
            guard !viewport.isEmpty else { return nil }
            let centred = pose.centered(in: viewport)
            x = (centred.center.x - viewport.minX) / viewport.width
            y = (centred.center.y - viewport.minY) / viewport.height
            angle = pose.angle.truncatingRemainder(dividingBy: 2 * .pi)
        }

        func restored(in viewport: CGRect) -> RulerGeometry {
            let centre = CGPoint(x: viewport.minX + x * viewport.width, y: viewport.minY + y * viewport.height)
            return RulerGeometry(center: centre, angle: angle).confined(to: viewport)
        }
    }

    // Keep axis-aligned strokes exactly on the boundary even at ±90°.
    var direction: CGPoint {
        let x = cos(angle), y = sin(angle)
        return CGPoint(x: abs(x) < 1e-10 ? 0 : x, y: abs(y) < 1e-10 ? 0 : y)
    }
    var normal: CGPoint {
        let u = direction
        return CGPoint(x: -u.y, y: u.x)
    }
    var angleLabel: String { String(Int((angle * 180 / .pi).rounded())) }
    private var nearestAngle: CGFloat { (angle / (.pi / 4)).rounded() * (.pi / 4) }
    var isSnapped: Bool { abs(angle - nearestAngle) < 1e-10 }

    func signedDistance(to point: CGPoint) -> CGFloat {
        let n = normal
        return (point.x - center.x) * n.x + (point.y - center.y) * n.y
    }

    func contains(_ point: CGPoint) -> Bool {
        abs(signedDistance(to: point)) < Self.thickness / 2
    }

    /// Local edges rotate with the band. At +90°, lower is the left edge.
    enum Edge: Sendable {
        case upper, lower
        fileprivate var sign: CGFloat { self == .upper ? -1 : 1 }
    }

    /// Choose once on touch-down. A stroke crossing inside keeps its original edge.
    func edge(near point: CGPoint, within distance: CGFloat = Self.snapDistance, includingInterior: Bool = false) -> Edge? {
        let d = signedDistance(to: point)
        let gap = abs(d) - Self.thickness / 2
        guard (includingInterior || gap >= 0), abs(gap) <= distance else { return nil }
        return d < 0 ? .upper : .lower
    }

    /// Keep the original side even when one sample jumps across the full strip.
    struct Stroke: Sendable {
        private let ruler: RulerGeometry
        private let edge: Edge
        private let snapped: Bool
        private let offset: CGFloat
        private let bounds: CGRect

        init(ruler: RulerGeometry, start: CGPoint, offset: CGFloat, bounds: CGRect) {
            self.ruler = ruler
            edge = ruler.signedDistance(to: start) < 0 ? .upper : .lower
            snapped = ruler.edge(near: start) != nil
            self.offset = offset
            self.bounds = bounds
        }

        func point(_ input: CGPoint) -> CGPoint? {
            if !snapped && edge.sign * ruler.signedDistance(to: input) > RulerGeometry.thickness / 2 + offset {
                return input
            }
            return ruler.projected(input, onto: edge, offset: offset, in: bounds)
        }
    }

    /// Offset outwards by the pen radius or stamp half-size. If the caller supplies
    /// usable bounds, clip along the edge so a corner never bends a straight stroke.
    func projected(_ point: CGPoint, onto edge: Edge, offset: CGFloat = 0, in bounds: CGRect? = nil) -> CGPoint? {
        let n = normal
        let target = (Self.thickness / 2 + offset) * edge.sign
        let delta = target - signedDistance(to: point)
        let p = CGPoint(x: point.x + n.x * delta, y: point.y + n.y * delta)
        guard let bounds else { return p }
        guard !bounds.isEmpty else { return nil }
        let u = direction
        var start = -CGFloat.infinity, end = CGFloat.infinity
        func clip(_ origin: CGFloat, _ step: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Bool {
            if step == 0 { return origin >= low && origin <= high }
            let a = (low - origin) / step, b = (high - origin) / step
            start = max(start, min(a, b))
            end = min(end, max(a, b))
            return start <= end
        }
        guard clip(p.x, u.x, bounds.minX, bounds.maxX),
              clip(p.y, u.y, bounds.minY, bounds.maxY) else { return nil }
        let travel = min(end, max(start, 0))
        return CGPoint(x: p.x + travel * u.x, y: p.y + travel * u.y)
    }

    func centered(in viewport: CGRect) -> Self {
        let p = CGPoint(x: viewport.midX, y: viewport.midY)
        let d = signedDistance(to: p), n = normal
        return Self(center: CGPoint(x: p.x - n.x * d, y: p.y - n.y * d), angle: angle)
    }

    /// Keep a draggable part of the strip on screen even after a resize.
    func confined(to viewport: CGRect) -> Self {
        let n = normal
        let extent = (abs(n.x) * viewport.width + abs(n.y) * viewport.height) / 2
        let midpoint = CGPoint(x: viewport.midX, y: viewport.midY)
        let d = min(extent, max(-extent, signedDistance(to: midpoint)))
        return Self(center: CGPoint(x: midpoint.x - n.x * d, y: midpoint.y - n.y * d), angle: angle)
    }

    func moved(by translation: CGSize) -> Self {
        Self(center: CGPoint(x: center.x + translation.width, y: center.y + translation.height), angle: angle)
    }

    /// Apply cumulative gesture deltas to the starting pose and initial touch midpoint.
    /// Rotate by the effective snapped angle so the pivot stays under the fingers.
    func rotated(by radians: CGFloat, around pivot: CGPoint, translation: CGSize = .zero, snapping: Bool = true) -> Self {
        var result = self
        result.angle += radians
        if snapping && abs(result.angle - result.nearestAngle) <= .pi / 360 {
            result.angle = result.nearestAngle
        }
        let delta = result.angle - angle
        let x = center.x - pivot.x, y = center.y - pivot.y
        result.center = CGPoint(x: pivot.x + x * cos(delta) - y * sin(delta),
                                y: pivot.y + x * sin(delta) + y * cos(delta))
        return result.moved(by: translation)
    }
}
