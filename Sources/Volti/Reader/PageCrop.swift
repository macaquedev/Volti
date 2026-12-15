import CoreGraphics
import GRDB

/// A page's visible region, as fractions of the whole page with the origin at the top left.
/// The PDF is never rewritten; ink stays in whole-page coordinates.
struct PageCrop: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pageCrop"
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    static let minimumSide: CGFloat = 0.1

    var scoreID: Int64
    var page: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var angle: Double = 0
    var split: Double?

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    static func isFull(_ rect: CGRect) -> Bool {
        abs(rect.minX) < 0.001 && abs(rect.minY) < 0.001 && abs(rect.width - 1) < 0.001 && abs(rect.height - 1) < 0.001
    }

    /// Clamps to the page and keeps both sides above the minimum.
    static func normalised(_ rect: CGRect) -> CGRect {
        let width = min(1, max(minimumSide, rect.width)), height = min(1, max(minimumSide, rect.height))
        return CGRect(x: min(1 - width, max(0, rect.minX)), y: min(1 - height, max(0, rect.minY)), width: width, height: height)
    }
}

/// Per-page non-destructive adjustments, keyed by physical page. Angles are degrees, clockwise;
/// a split is the fraction of the page height where the top half ends.
struct PageAdjustments: Equatable {
    var crops: [Int: CGRect] = [:]
    var angles: [Int: Double] = [:]
    var splits: [Int: Double] = [:]

    static let maximumAngle = 5.0
    static let splitRange = 0.15...0.85

    var isEmpty: Bool { crops.isEmpty && angles.isEmpty && splits.isEmpty }

    mutating func reset(page: Int) {
        crops[page] = nil
        angles[page] = nil
        splits[page] = nil
    }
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
