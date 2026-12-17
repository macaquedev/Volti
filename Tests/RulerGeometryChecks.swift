import Foundation

struct RulerGeometryChecks {
    private static func close(_ actual: CGFloat, _ expected: CGFloat, within tolerance: CGFloat = 1e-7) {
        precondition(abs(actual - expected) <= tolerance, "expected \(expected), got \(actual)")
    }

    static func run() {
        let viewport = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        let initial = RulerGeometry(viewport: viewport.size)
        close(initial.center.x, 512)
        close(initial.center.y, 956.2)
        precondition(initial.angleLabel == "8" && !initial.isSnapped)
        checkMeasuredStrokes()
        checkShapeEndpoints()
        checkPaths(in: viewport)
        checkBounds()
        checkRotations(initial)
        let moved = initial.moved(by: CGSize(width: -32, height: -104))
        let position = RulerGeometry.Position(moved, in: viewport)!
        let restored = position.restored(in: viewport)
        close(restored.signedDistance(to: moved.center), 0)
        close(restored.angle, moved.angle)
        precondition(RulerGeometry.Position(initial, in: .zero) == nil)
        let vertical = RulerGeometry(center: CGPoint(x: -4000, y: 675), angle: .pi / 2)
        close(vertical.confined(to: viewport).center.x, 0)
        let resized = RulerGeometry.Position(vertical, in: viewport)!.restored(in: CGRect(x: 0, y: 0, width: 360, height: 720))
        precondition(resized.contains(CGPoint(x: 1, y: 300)))
        print("Ruler pen and stamp alignment, bounded projection, pivot and angle checks passed")
    }

    private static func checkShapeEndpoints() {
        let pose = RulerGeometry(center: CGPoint(x: 512, y: 675.12), angle: 7.45 * .pi / 180)
        for (x, y, targetX, targetY) in [(115.0, 277.0, 113.2, 288.4), (226, 373, 227, 364),
                                         (182, 302, 182.8, 297.4), (353, 375, 352, 380.4)] {
            let input = CGPoint(x: x * 2, y: y * 2)
            let edge = pose.edge(near: input, includingInterior: true)!
            let p = pose.projected(input, onto: edge)!
            close(p.x / 2, targetX, within: 0.6)
            close(p.y / 2, targetY, within: 0.6)
        }
        for p in [CGPoint(x: 424, y: 536), CGPoint(x: 810, y: 696)] {
            precondition(pose.edge(near: p, includingInterior: true) == nil)
        }
    }

    private static func checkMeasuredStrokes() {
        // Convert the synthetic iPad taps to points and compare with visible centers.
        let ruler = RulerGeometry(center: CGPoint(x: 512, y: 674.94), angle: -0.81 * .pi / 180)
        precondition(!ruler.isSnapped && ruler.angleLabel == "-1")
        let pen = CGPoint(x: 222, y: 600)
        precondition(ruler.edge(near: pen) == .upper)
        let end = CGPoint(x: 670, y: 630)
        precondition(ruler.contains(end) && ruler.edge(near: end) == nil)
        close(ruler.projected(pen, onto: .upper, offset: 1)!.y, 618, within: 1)
        close(ruler.projected(end, onto: .upper, offset: 1)!.y, 611.5, within: 1)
        for point in [CGPoint(x: 368, y: 602), CGPoint(x: 518, y: 588)] {
            precondition(ruler.edge(near: point) == .upper)
            let mark = ruler.projected(point, onto: .upper, offset: 18)!
            close(ruler.signedDistance(to: mark), -78)
            close(mark.y, point.x == 368 ? 599 : 597, within: 1)
        }
        precondition(ruler.edge(near: CGPoint(x: 646, y: 576)) == nil)

        let vertical = RulerGeometry(center: ruler.center, angle: .pi / 2)
        for point in [CGPoint(x: 442, y: 516), CGPoint(x: 426, y: 624), CGPoint(x: 418, y: 728)] {
            precondition(vertical.edge(near: point) == .lower)
            let stamp = vertical.projected(point, onto: .lower, offset: 18)!
            close(stamp.x, 434)
            close(stamp.y, point.y)
        }
        close(vertical.projected(CGPoint(x: 474, y: 830), onto: .lower, offset: 1)!.x, 451)
    }

    private static func checkPaths(in bounds: CGRect) {
        // Reproduce the synthetic two-point drags in viewport points.
        func tap(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * 2, y: y * 2) }
        let ruler = RulerGeometry(center: tap(256, 336.87), angle: -0.90 * .pi / 180)
        func path(_ start: CGPoint) -> RulerGeometry.Stroke {
            RulerGeometry.Stroke(ruler: ruler, start: start, offset: 1, bounds: bounds)
        }

        // Close starts stay on the initial edge even when moving away.
        for (start, end, distance) in [(tap(73, 293), tap(143, 318), -61.0),
                                       (tap(72, 298), tap(204, 188), -61.0),
                                       (tap(92, 377), tap(280, 381), 61.0),
                                       (tap(285, 376), tap(371, 442), 61.0)] {
            let stroke = path(start)
            let a = stroke.point(start)!, b = stroke.point(end)!
            close(ruler.signedDistance(to: a), CGFloat(distance))
            close(ruler.signedDistance(to: b), CGFloat(distance))
            // Measured lower edge in RReturn has slope −0.01571.
            close((b.y - a.y) / (b.x - a.x), -0.01571, within: 0.00001)
        }

        // A far start stays free during approach, even inside the snap distance.
        for (start, end) in [(tap(70, 461), tap(251, 387)), (tap(340, 403), tap(398, 378))] {
            let stroke = path(start)
            precondition(stroke.point(start) == start && stroke.point(end) == end)
        }
        for (start, end) in [(tap(175, 289), tap(251, 319)), (tap(286, 245), tap(387, 423))] {
            let stroke = path(start)
            precondition(stroke.point(start) == start)
            let approach = tap(218, 306)
            precondition(stroke.point(approach) == approach)
            close(ruler.signedDistance(to: stroke.point(end)!), -61)
        }
        // RuleCrossExit pulled away after crossing, then met the same edge again.
        let crossing = path(tap(65, 212))
        precondition(crossing.point(tap(65, 212)) == tap(65, 212))
        close(ruler.signedDistance(to: crossing.point(tap(157, 340))!), -61)
        close(ruler.signedDistance(to: crossing.point(tap(226, 318))!), -61)
        precondition(crossing.point(tap(286, 240)) == tap(286, 240))
        precondition(crossing.point(tap(370, 290)) == tap(370, 290))
        close(ruler.signedDistance(to: crossing.point(tap(410, 327))!), -61)

        let flat = RulerGeometry(center: tap(256, 330), angle: 0)
        let lower = RulerGeometry.Stroke(ruler: flat, start: tap(200, 420), offset: 5, bounds: bounds)
        close(lower.point(tap(200, 361))!.y, 725)
        close(lower.point(tap(200, 100))!.y, 725)
    }

    private static func checkBounds() {
        let bounds = CGRect(x: 20, y: 30, width: 300, height: 240)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let vertical = RulerGeometry(center: CGPoint(x: bounds.minX + 60, y: 120), angle: -.pi / 2)
        let boundary = vertical.projected(CGPoint(x: 0, y: 1_000), onto: .upper, in: bounds)
        precondition(boundary == CGPoint(x: bounds.minX, y: bounds.maxY))
        for index in -8...8 {
            let ruler = RulerGeometry(center: center, angle: CGFloat(index) * .pi / 8)
            let n = ruler.normal, u = ruler.direction
            for edge in [RulerGeometry.Edge.upper, .lower] {
                let sign: CGFloat = edge == .upper ? -1 : 1
                let tap = CGPoint(x: center.x + sign * n.x * 78, y: center.y + sign * n.y * 78)
                precondition(ruler.edge(near: tap) == edge && ruler.edge(near: tap, within: 10) == nil)
                for travel: CGFloat in [-1000, 1000] {
                    let far = CGPoint(x: tap.x + u.x * travel, y: tap.y + u.y * travel)
                    let clipped = ruler.projected(far, onto: edge, offset: 18, in: bounds)!
                    close(ruler.signedDistance(to: clipped), sign * 78)
                    precondition(bounds.insetBy(dx: -1e-6, dy: -1e-6).contains(clipped))
                    precondition(!bounds.insetBy(dx: 1e-6, dy: 1e-6).contains(clipped))
                    precondition((clipped.x - tap.x) * u.x * travel + (clipped.y - tap.y) * u.y * travel > 0)
                }
                precondition(ruler.projected(center, onto: edge, in: .zero) == nil)
                precondition(ruler.projected(center, onto: edge, offset: 300, in: bounds) == nil)
            }
        }
    }

    private static func checkRotations(_ initial: RulerGeometry) {
        let pivot = CGPoint(x: 172, y: 234), shift = CGSize(width: 28, height: -14)
        for degrees: CGFloat in [-98.2, -53.2, -8.2, 37.2, 82.2] {
            let delta = degrees * .pi / 180
            let pose = initial.rotated(by: delta, around: pivot, translation: shift)
            precondition(pose.isSnapped)
            let moved = CGPoint(x: 200, y: 220)
            close(pose.signedDistance(to: moved), initial.signedDistance(to: pivot))
            let free = initial.rotated(by: delta, around: pivot, snapping: false)
            precondition(!free.isSnapped)
            let viewport = CGRect(x: 50, y: 30, width: 900, height: 1250)
            let balanced = pose.centered(in: viewport)
            close(balanced.signedDistance(to: pivot), pose.signedDistance(to: pivot))
            close((balanced.center.x - viewport.midX) * pose.direction.x +
                  (balanced.center.y - viewport.midY) * pose.direction.y, 0)
            let restored = free.rotated(by: -delta, around: pivot, snapping: false)
            close(restored.center.x, initial.center.x)
            close(restored.center.y, initial.center.y)
        }
    }
}
