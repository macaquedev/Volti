import Foundation
#if canImport(UIKit)
import UIKit

extension PageRenderer {
    func staffPlacement(physical page: Int) async -> StaffPlacement? {
        do {
            let raster = try await staffRaster(physical: page, paperOnly: true)
            return try StaffPlacement(raster.pixels, width: raster.width, height: raster.height)
        } catch { return nil }
    }

    func staffRaster(physical page: Int, paperOnly: Bool) async throws -> (pixels: [UInt8], width: Int, height: Int) {
        try Task.checkCancellation()
        guard documentRange.contains(page) else { throw CocoaError(.fileReadCorruptFile) }
        let aspect = pageAspect(of: page)
        guard aspect.isFinite, aspect > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let target = min(CGFloat(StaffScan.maxWidth), CGFloat(StaffScan.maxHeight) * aspect)
        guard target >= 1, target / aspect >= 1 else { throw CocoaError(.fileReadCorruptFile) }
        let image = await originalPageImage(physical: page, width: target, paperOnly: paperOnly)
        try Task.checkCancellation()
        guard let source = image?.cgImage else { throw CocoaError(.fileReadCorruptFile) }
        let scale = min(1, target / CGFloat(source.width), CGFloat(StaffScan.maxHeight) / CGFloat(source.height))
        let width = Int((CGFloat(source.width) * scale).rounded())
        let height = Int((CGFloat(source.height) * scale).rounded())
        guard width > 0, height > 0,
              let pixels = CropDetector.grayPixels(source, width: width, height: height, quality: .medium)
        else { throw CocoaError(.fileReadCorruptFile) }
        return (pixels, width, height)
    }
}
#endif

/// Common row detection for Reflow systems and individual repeat bars.
struct StaffScan {
    static let maxWidth = 1224, maxHeight = 1800
    static func valid(width: Int, height: Int, count: Int) -> Bool {
        (1...maxWidth).contains(width) && (1...maxHeight).contains(height) && count / width >= height
    }

    struct Row {
        var left = Int.max
        var right = -1
        var count = 0
    }

    let rows: [Row]
    let lines: [Range<Int>]
    let groups: [Range<Int>]

    init(_ pixels: [UInt8], width: Int, height: Int, columns: Range<Int>) throws {
        try Task.checkCancellation()
        guard Self.valid(width: width, height: height, count: pixels.count),
              columns.lowerBound >= 0, columns.upperBound <= width, !columns.isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }
        var rows = [Row](repeating: Row(), count: height)
        var lines: [Range<Int>] = []
        for y in rows.indices {
            if y.isMultiple(of: 64) { try Task.checkCancellation() }
            var row = Row()
            for x in columns where pixels[y * width + x] < 200 {
                row.left = min(row.left, x)
                row.right = x
                row.count += 1
            }
            rows[y] = row
            // Collapse multi-pixel horizontal rules into a single band.
            if row.count > columns.count / 3 {
                if let previous = lines.last, previous.upperBound == y {
                    lines[lines.count - 1] = previous.lowerBound..<(y + 1)
                } else {
                    lines.append(y..<(y + 1))
                }
            }
        }

        var groups: [Range<Int>] = []
        var i = 0
        while i + 5 <= lines.count {
            let staff = lines[i..<(i + 5)]
            let top = lines[i].lowerBound
            let span = lines[i + 4].lowerBound - top
            i += 1
            // Require five thin, evenly spaced rules.
            guard span >= 12, staff.enumerated().allSatisfy({ index, band in
                band.count <= span / 8 && abs(4 * (band.lowerBound - top) - index * span) <= max(4, span / 4)
            }) else { continue }
            groups.append(staff.indices)
            i += 4
        }
        self.rows = rows
        self.lines = lines
        self.groups = groups
    }
}

/// A small page-local index. Each sample looks across 10% of the sheet, with
/// adjacent windows overlapping to retain support near the ends of staves.
struct StaffPlacement: Sendable {
    private static let steps = 20
    private let samples: [[CGRect]]
    private let scale: CGFloat

    init(_ pixels: [UInt8], width: Int, height: Int) throws {
        guard StaffScan.valid(width: width, height: height, count: pixels.count) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        scale = CGFloat(width) / AnnotationSpace.width
        let radius = max(1, width / Self.steps)
        samples = try (0...Self.steps).map { index in
            let x = index * width / Self.steps
            let columns = max(0, x - radius)..<min(width, x + radius)
            let scan = try StaffScan(pixels, width: width, height: height, columns: columns)
            return scan.groups.compactMap { scan.staffBounds($0) }
        }
    }

    /// Collect only complete staves spanned by the drag at the bar's final x.
    /// Return ordered limits. The caller keeps the drag direction and manual fallback.
    func lookup(from start: CGPoint, to end: CGPoint) -> [ClosedRange<CGFloat>] {
        guard (0...AnnotationSpace.width).contains(end.x), start.y.isFinite, end.y.isFinite else { return [] }
        let index = Int((end.x * CGFloat(Self.steps) / AnnotationSpace.width).rounded())
        let x = end.x * scale
        // Allow two raster pixels for touch and line rasterization rounding.
        let low = min(start.y, end.y) * scale - 2
        let high = max(start.y, end.y) * scale + 2
        return samples[index].compactMap { rect in
            guard rect.minX <= x, x <= rect.maxX, low <= rect.minY, rect.maxY <= high else { return nil }
            return (rect.minY / scale)...(rect.maxY / scale)
        }
    }
}

private extension StaffScan {
    func staffBounds(_ group: Range<Int>) -> CGRect? {
        let first = lines[group.lowerBound], last = lines[group.upperBound - 1]
        let spacing = (last.lowerBound - first.lowerBound) / 4
        // Six evenly spaced rules (e.g. tablature) are not a five-line staff.
        if group.upperBound < lines.count,
           abs(lines[group.upperBound].lowerBound - last.lowerBound - spacing) <= 1 { return nil }
        var left = 0, right = Int.max
        for line in lines[group] {
            guard let row = rows[line].max(by: { $0.count < $1.count }) else { return nil }
            left = max(left, row.left)
            right = min(right, row.right)
        }
        guard right > left else { return nil }
        let top = CGFloat(first.lowerBound + first.upperBound) / 2
        let bottom = CGFloat(last.lowerBound + last.upperBound) / 2
        return CGRect(x: CGFloat(left), y: top, width: CGFloat(right + 1 - left), height: bottom - top)
    }
}
