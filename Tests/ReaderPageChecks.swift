import Foundation

@main
struct ReaderPageChecks {
    static func main() {
        for invalid in [-1..<2, 0..<0, 1..<1, 3..<5, 4..<5] {
            precondition(ReaderPageMap(documentRange: invalid, physicalCount: 4) == nil)
        }
        let item = ReaderPageMap(documentRange: 1..<3, physicalCount: 4)!
        precondition(item.frames.map(\.physical) == [1, 2])
        precondition(item.firstFrame(of: 0) == nil && item.firstFrame(of: 3) == nil)
        precondition(item.firstFrame(of: 1) == 0 && item.firstFrame(of: 2) == 1)
        precondition(item.virtualPage(for: LastPosition(page: .max, half: .max)) == 1)
        precondition(item.virtualPage(for: LastPosition(page: .min, half: .min)) == 0)

        // Exercise every subrange, including one-page and full-parent readers,
        // with splits on the first, last, both and neither of their endpoints.
        let crop = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        for start in 0..<4 {
            for end in start..<4 {
                for mask in 0..<16 {
                    let range = start..<(end + 1)
                    var adjustments = PageAdjustments(crops: [1: crop], angles: [2: 3])
                    for page in 0..<4 where mask & (1 << page) != 0 { adjustments.splits[page] = 0.5 }
                    let map = ReaderPageMap(documentRange: range, physicalCount: 4, adjustments: adjustments, marginZoom: 1.2)!
                    var index = 0
                    for physical in range {
                        precondition(map.firstFrame(of: physical) == index)
                        let regions = adjustments.regions(physical, marginZoom: 1.2)
                        for (half, region) in regions.enumerated() {
                            let frame = map.frames[index]
                            precondition(frame.physical == physical && frame.region == region)
                            precondition(frame.angle == (physical == 2 ? 3 : 0))
                            let saved = LastPosition(page: physical - start, half: half)
                            precondition(map.position(of: index) == saved)
                            precondition(map.virtualPage(for: saved) == index)
                            index += 1
                        }
                    }
                    precondition(map.frames.count == index)
                }
            }
        }
        print("PASS: absolute PDF indices, item endpoints, relative saved positions and 160 crop/split mappings")
    }
}
