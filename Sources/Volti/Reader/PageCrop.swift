import Foundation
import GRDB

extension PageCrop: FetchableRecord, PersistableRecord {
    static let databaseTableName = "pageCrop"
}

/// What one reader page shows: a region of a physical page, in that page's rotated space.
struct PageFrame: Equatable {
    var physical: Int
    var region: CGRect
    var angle: Double
    var aspect: CGFloat
    var isSplit: Bool

    /// Maps a point in page-space fractions to fractions of `region`.
    func viewPoint(x: Double, y: Double) -> CGPoint {
        let rotated = Self.rotate(CGPoint(x: x, y: y), degrees: angle, aspect: aspect)
        return CGPoint(x: (rotated.x - region.minX) / region.width, y: (rotated.y - region.minY) / region.height)
    }

    /// Whether a marker stored against a physical page belongs on this reader page.
    func shows(page: Int, x: Double, y: Double) -> Bool {
        page == physical && (!isSplit || contains(x: x, y: y))
    }

    func contains(x: Double, y: Double) -> Bool {
        let rotated = Self.rotate(CGPoint(x: x, y: y), degrees: angle, aspect: aspect)
        return region.contains(rotated)
    }

    /// Rotates a fractional page point about the page centre, in pixel space so the turn is rigid.
    static func rotate(_ point: CGPoint, degrees: Double, aspect: CGFloat) -> CGPoint {
        guard degrees != 0 else { return point }
        let radians = degrees * .pi / 180
        let dx = (point.x - 0.5) * aspect, dy = point.y - 0.5
        let x = dx * cos(radians) - dy * sin(radians), y = dx * sin(radians) + dy * cos(radians)
        return CGPoint(x: x / aspect + 0.5, y: y + 0.5)
    }
}
