import Foundation

@main
struct PDFInkComponentChecks {
    static func main() {
        // The path runs from (100,100) to (400,100). A full cut removed
        // the middle, then a shallow cut left only the top of the right end.
        let left = CGRect(x: 120, y: 90, width: 80, height: 20)
        let right = CGRect(x: 260, y: 90, width: 80, height: 20)
        let strip = CGRect(x: 260, y: 92, width: 80, height: 4)
        func edges(_ parts: [CGRect], _ ranges: [ClosedRange<CGFloat>]) -> IndexSet {
            PDFInkEdge.edgeComponents(count: parts.count, ranges: ranges) { distance in
                parts.firstIndex { $0.contains(CGPoint(x: 100 + distance, y: 100)) }
            }
        }
        precondition(edges([left, right], [20...100, 160...240]).isEmpty)
        precondition(edges([left, strip], [20...100]) == IndexSet(integer: 1))
        precondition(edges([strip, left], [20...40, 65...85]) == IndexSet(integer: 0))
        precondition(edges([strip, left], [110...120]).isEmpty) // unknown centre, keep original
        precondition(edges([left], []).isEmpty)
        precondition(edges(Array(repeating: strip, count: 9), []).isEmpty)
        let samples: [PDFInkEdge.Sample] = (100...400).map { (CGPoint(x: $0, y: 100), 16) }
        let recovered = PDFInkEdge.project(samples, bounds: strip) { a, b in
            guard a.x >= strip.minX, a.x <= strip.maxX else { return [] }
            return [(CGPoint(x: a.x, y: max(a.y, strip.minY)), CGPoint(x: a.x, y: min(b.y, strip.maxY)))]
        }
        precondition(recovered?.width == 4)
        precondition(recovered?.paths.first?.first == CGPoint(x: 260, y: 94))
        precondition(recovered?.paths.first?.last == CGPoint(x: 340, y: 94))

        // A single ray towards the combined bounding box misses both dot lobes.
        let lobes = [CGRect(x: 104, y: 98, width: 4, height: 4),
                     CGRect(x: 98, y: 104, width: 4, height: 4)]
        let dot: [PDFInkEdge.Sample] = [(CGPoint(x: 100, y: 100), 16)]
        let dots = edges(lobes, []).compactMap { i in
            PDFInkEdge.project(dot, bounds: lobes[i]) { a, b in
                if a.x == b.x { return [(CGPoint(x: a.x, y: 104), b)] }
                if a.y == b.y { return [(CGPoint(x: 104, y: a.y), b)] }
                return []
            }
        }
        precondition(dots.map(\.width) == [4, 4])
        precondition(dots.flatMap(\.paths) == [[CGPoint(x: 106, y: 100)], [CGPoint(x: 100, y: 106)]])
        checkClippedLine()
        checkSplitBand()
        checkNotchedLine()
        checkProjectedSegments()
        checkIsolatedFragments()
        print("PASS disconnected ink, centreline preservation, bounded fallback, clipped dots and straight strokes")
    }

    static func checkIsolatedFragments() {
        let samples: [PDFInkEdge.Sample] = (100...400).map { (CGPoint(x: $0, y: 100), 16) }
        let cap = CGRect(x: 401, y: 98, width: 4, height: 4)
        let sliver = CGRect(x: 150.1, y: 93, width: 0.8, height: 3)
        for box in [cap, sliver] {
            // Neither rectangle contains any perpendicular sample line.
            precondition(PDFInkEdge.project(samples, bounds: box) { a, _ in
                precondition(a.x < box.minX || a.x > box.maxX)
                return []
            } == nil)
            let nib = PDFInkEdge.nearestNib(samples, to: box)!
            precondition(nib.location == CGPoint(x: min(400, box.midX), y: 100))
            // Both synthetic rectangles fit entirely inside the chosen nib.
            for x in [box.minX, box.maxX] {
                for y in [box.minY, box.maxY] {
                    precondition(hypot(x - nib.location.x, y - nib.location.y) <= nib.width / 2)
                }
            }
            let edge = PDFInkEdge.isolated(bounds: box) { [($0, $1)] }!
            precondition(abs(edge.width - box.width) < 0.001)
            let a = edge.paths[0][0], b = edge.paths[0][1]
            precondition(hypot(b.x - a.x, b.y - a.y) == max(box.width, box.height))
        }
        let offStroke = CGRect(x: 420, y: 100, width: 2, height: 2)
        precondition(PDFInkEdge.nearestNib(samples, to: offStroke) == nil)
        precondition(PDFInkEdge.isolated(bounds: .null) { _, _ in fatalError() } == nil)
        precondition(PDFInkEdge.isolated(bounds: cap) { _, _ in [] } == nil)
        let varying: [PDFInkEdge.Sample] = [(.zero, 6), (CGPoint(x: 20, y: 20), 12)]
        let near = PDFInkEdge.nearestNib(varying, to: CGRect(x: 10, y: 8, width: 2, height: 2))
        precondition(near?.location == CGPoint(x: 10, y: 10) && near?.width == 6)
    }

    static func checkProjectedSegments() {
        // The editable path for this iPad lasso fragment previously stopped
        // after one point while the PDF appearance covered the full 220.
        let points = (537...757).map { CGPoint(x: CGFloat($0) + 0.656, y: 259.702) }
        let dot = CGPoint(x: 810, y: 272)
        let strip = PDFInkEdge(paths: [points, [dot]], width: 4.034)
        let entire = strip.clippingSegments { [($0, $1)] }
        precondition(entire?.paths == [points, [dot]] && entire?.width == strip.width)

        let left = CGPoint(x: 608.75, y: 259.702)
        let right = CGPoint(x: 609.25, y: 259.702)
        let split = strip.clippingSegments { a, b in
            if a.x < left.x && b.x > right.x { return [(a, left), (right, b)] }
            return [(a, b)]
        }
        precondition(split?.paths.count == 3 && split?.paths[0].last == left)
        precondition(split?.paths[1].first == right && split?.paths[1].last == points.last)
        precondition(split?.paths[2] == [dot])
    }

    static func checkNotchedLine() {
        let samples: [PDFInkEdge.Sample] = [(CGPoint(x: 0, y: 100), 16), (CGPoint(x: 300, y: 100), 16)]
        // The adapter returns only the gap inside the nib. The broad lower band
        // and two shorter upper bands share one width and overlap by eight.
        let cut = [CGPoint(x: 60, y: 92), CGPoint(x: 100, y: 92), CGPoint(x: 220, y: 92),
                   CGPoint(x: 216, y: 96), CGPoint(x: 60, y: 96)]
        let expected = [
            [CGPoint(x: 0, y: 102), CGPoint(x: 300, y: 102)],
            [CGPoint(x: 0, y: 98), CGPoint(x: 54, y: 98)],
            [CGPoint(x: 226, y: 98), CGPoint(x: 300, y: 98)]]
        for offset in cut.indices {
            let shifted = Array(cut[offset...] + cut[..<offset])
            for polygon in [shifted, Array(shifted.reversed())] {
                let line = PDFInkEdge.notchedLine(samples) { normal, envelope in
                    precondition(normal == CGPoint(x: 0, y: 1))
                    precondition(envelope == CGRect(x: -8, y: 92, width: 316, height: 16))
                    return polygon
                }
                precondition(line?.width == 12 && line?.paths == expected)
            }
        }
        let vertical = samples.map { (CGPoint(x: -$0.location.y, y: $0.location.x), $0.width) }
        let rotated = PDFInkEdge.notchedLine(vertical) { _, _ in cut }
        precondition(rotated?.paths == expected.map { $0.map { CGPoint(x: -$0.y, y: $0.x) } })
        let bottom = cut.map { CGPoint(x: $0.x, y: 200 - $0.y) }
        precondition(PDFInkEdge.notchedLine(samples) { _, _ in bottom }?.paths[0][0].y == 98)
        let reverse = PDFInkEdge.notchedLine(samples.reversed()) { _, _ in cut.map { CGPoint(x: -$0.x, y: -$0.y) } }
        precondition(reverse?.width == 12 && reverse?.paths.first?.first == expected[0][1])
        for gap in [[], Array(cut.prefix(3)), Array(cut.dropLast()),
                    cut.map({ CGPoint(x: $0.x, y: $0.y + 1) }),
                    cut.map({ CGPoint(x: $0.x - 50, y: $0.y) }),
                    cut.map({ CGPoint(x: $0.x / 10 + 50, y: $0.y) }),
                    cut.map({ CGPoint(x: $0.x, y: 92 + 2 * ($0.y - 92)) })] {
            precondition(PDFInkEdge.notchedLine(samples) { _, _ in gap } == nil)
        }
        for middle: PDFInkEdge.Sample in [(CGPoint(x: 100, y: 101), 16), (CGPoint(x: 100, y: 100), 12),
                                           (CGPoint(x: -10, y: 100), 16)] {
            precondition(PDFInkEdge.notchedLine([samples[0], middle, samples[1]]) { _, _ in cut } == nil)
        }
        print("PASS notched ink, shared width, cap clearances, winding, rotation and conservative fallback")
    }

    static func checkSplitBand() {
        let spans: [[PDFInkEdge.Sample]] = [120...200, 260...340].map { range in
            range.map { (CGPoint(x: $0, y: 100), 16) }
        }
        let band = PDFInkEdge.clippedLines(spans) { _ in [96...110, 96...110] }
        precondition(band?.width == 12, "Split spans should retain the shaved border")
        precondition(band?.paths == spans.map { $0.map { CGPoint(x: $0.location.x, y: 102) } })
        let vertical: [[PDFInkEdge.Sample]] = spans.map { $0.map { (CGPoint(x: -$0.location.y, y: $0.location.x), $0.width) } }
        let rotated = PDFInkEdge.clippedLines(vertical) { _ in [96...110, 96...110] }
        precondition(rotated?.paths == band?.paths.map { $0.map { CGPoint(x: -$0.y, y: $0.x) } })

        // A union bounding box alone cannot identify different cuts.
        precondition(PDFInkEdge.clippedLines(spans) { _ in [96...110] } == nil)
        precondition(PDFInkEdge.clippedLines(spans) { _ in [96...110, 97...110] } == nil)
        precondition(PDFInkEdge.clippedLines(spans) { _ in [96...110, 96...106] } == nil)
        precondition(PDFInkEdge.clippedLines(spans) { _ in [92...110, 92...110] } == nil)
        var changed = spans
        changed[1] = changed[1].map { (CGPoint(x: $0.location.x, y: 101), 16) }
        precondition(PDFInkEdge.clippedLines(changed) { _ in [96...110, 96...110] } == nil)
        changed[1] = spans[1].map { ($0.location, 14) }
        precondition(PDFInkEdge.clippedLines(changed) { _ in [96...110, 96...110] } == nil)
        changed[1] = Array(spans[1].prefix(3))
        precondition(PDFInkEdge.clippedLines(changed) { _ in [96...110, 96...110] } == nil)
    }

    static func checkClippedLine() {
        let samples: [PDFInkEdge.Sample] = (0...200).map { (CGPoint(x: CGFloat($0), y: 100), 16) }
        let line = PDFInkEdge.clippedLines([samples]) { n in
            precondition(n == CGPoint(x: 0, y: 1))
            return [96...110]
        }
        precondition(line?.width == 12)
        precondition(line?.paths[0].first == CGPoint(x: 0, y: 102))
        precondition(line?.paths[0].last == CGPoint(x: 200, y: 102))
        let reversed = PDFInkEdge.clippedLines([samples.reversed()]) { _ in [-110 ... -96] }
        precondition(reversed?.paths[0].last == line?.paths[0].first && reversed?.width == line?.width)
        let diagonal: [PDFInkEdge.Sample] = [(.zero, 20), (CGPoint(x: 30, y: 40), 20)]
        let shifted = PDFInkEdge.clippedLines([diagonal]) { _ in [-5...12] }
        precondition(shifted?.paths[0].first == CGPoint(x: -2, y: 1.5) && shifted?.width == 15)
        precondition(PDFInkEdge.clippedLines([samples]) { _ in [90...110] } == nil)
        precondition(PDFInkEdge.clippedLines([samples]) { _ in [92...97] } == nil)
        var irregular = samples
        irregular[1].width = 10
        precondition(PDFInkEdge.clippedLines([irregular]) { _ in [96...110] } == nil)
        irregular[1] = (CGPoint(x: 1, y: 99), 16)
        precondition(PDFInkEdge.clippedLines([irregular]) { _ in [96...110] } == nil)
    }
}
