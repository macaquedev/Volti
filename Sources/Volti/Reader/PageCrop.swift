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
