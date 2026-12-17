import Foundation
#if canImport(UIKit)
import UIKit
#endif

enum ReflowDetector {
    #if canImport(UIKit)
    static func detect(renderer: PageRenderer, page: Int) async throws -> [CGRect] {
        let raster = try await renderer.staffRaster(physical: page, paperOnly: false)
        return try zones(raster.pixels, width: raster.width, height: raster.height)
    }
    #endif

    private typealias Row = StaffScan.Row

    static func zones(_ pixels: [UInt8], width: Int, height: Int) throws -> [CGRect] {
        let scan = try StaffScan(pixels, width: width, height: height, columns: 0..<max(0, width))
        let rows = scan.rows, lines = scan.lines
        var staves: [Range<Int>] = []
        for group in scan.groups {
            let top = lines[group.lowerBound].lowerBound
            let bottom = lines[group.upperBound - 1].upperBound
            // Reflow requires notation between the rules as well.
            guard rows[top..<bottom].contains(where: { $0.count > width / 40 && $0.count <= width / 3 }) else { continue }
            staves.append(top..<bottom)
        }

        var zones: [CGRect] = []
        // A solid, full-bleed header is a zone in its own right. Require a
        // substantial band at the top, allowing light text on the dark fill.
        // Check darkness only for that candidate, not every rule on the page.
        if let header = lines.first, header.lowerBound == 0,
           header.count >= max(12, width / 16), header.count < height,
           header.allSatisfy({ y in
               let start = y * width, end = start + width
               return pixels[start] < 64 && pixels[end - 1] < 64 &&
                   pixels[start..<end].count(where: { $0 < 64 }) >= width * 4 / 5
           }) {
            zones.append(bounds(of: header, rows: rows, width: width))
        }

        // Isolated staves, even with notes, do not create reflow zones.
        var first = 0
        for index in staves.indices {
            try Task.checkCancellation()
            let current = staves[index]
            if index + 1 < staves.count {
                let gap = current.upperBound..<staves[index + 1].lowerBound
                // A barline must actually cross the gap. A run of unrelated
                // marks at different horizontal positions is not a connector.
                if gap.count <= 3 * current.count, rows[gap].allSatisfy({ $0.count > 0 }),
                   (0..<width).contains(where: { x in gap.allSatisfy { pixels[$0 * width + x] < 200 } }) {
                    continue
                }
            }
            if first < index {
                zones.append(systemBounds(first: staves[first], last: current, rows: rows, width: width))
            }
            first = index + 1
        }
        return zones
    }

    private static func systemBounds(first: Range<Int>, last: Range<Int>, rows: [Row], width: Int) -> CGRect {
        let height = rows.count
        var top = first.lowerBound, bottom = last.upperBound
        // Include stems and clefs, bounded so a stray vertical mark
        // cannot drag a zone across the page.
        let upper = max(0, top - first.count)
        let lower = min(height, bottom + last.count)
        while top > upper && rows[top - 1].count > 0 { top -= 1 }
        while bottom < lower && rows[bottom].count > 0 { bottom += 1 }
        return bounds(of: top..<bottom, rows: rows, width: width)
    }

    private static func bounds(of band: Range<Int>, rows: [Row], width: Int) -> CGRect {
        let height = rows.count
        let top = band.lowerBound, bottom = band.upperBound
        let left = rows[band].map(\.left).min() ?? 0
        let right = rows[band].map(\.right).max() ?? width - 1
        // The editor's measured boxes fall on a 256-column grid,
        // with one cell of padding around the ink.
        let cell = CGFloat(width) / 256
        func edge(_ pixel: Int, _ padding: CGFloat) -> CGFloat {
            ((CGFloat(pixel) / cell).rounded() + padding) * cell
        }
        let x = max(0, edge(left, -1)), y = max(0, edge(top, -1))
        let maxX = min(CGFloat(width), edge(right + 1, 1))
        let maxY = min(CGFloat(height), edge(bottom, 1))
        return CGRect(x: x / CGFloat(width), y: y / CGFloat(height),
                      width: (maxX - x) / CGFloat(width), height: (maxY - y) / CGFloat(height))
    }
}
