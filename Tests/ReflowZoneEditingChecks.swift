import Foundation

@main
enum ReflowZoneEditingChecks {
    static func main() {
        typealias Editing = ReflowZoneEditing
        let safeHeight: CGFloat = 1366 - 32 - 25
        let raised = Editing.toolbarOffset(0, by: -418.5, height: safeHeight)
        precondition(raised == -418.5)
        precondition(Editing.toolbarOffset(raised, by: 0, height: safeHeight) == raised)
        precondition(Editing.toolbarOffset(raised, by: 103, height: safeHeight) == -315.5)
        precondition(Editing.toolbarOffset(raised, by: -2000, height: safeHeight) == 44 - safeHeight)
        precondition(Editing.toolbarOffset(raised, by: 2000, height: safeHeight) == 0)
        precondition(Editing.toolbarOffset(raised, by: 10, height: 300) == -246)
        // Letter sheet on the 2048 × 2732 display, starting 64 pixels below the top.
        let size = CGSize(width: 1024, height: CGFloat(1024) * 792 / 612)
        let box = Editing.newZone(pageHeight: size.height, windowHeight: 1366)
        let frame = Editing.frame(box, in: size)
        func pixelY(_ position: CGFloat) -> Int { Int(((32 + position) * 2).rounded()) }
        precondition(frame.minX == 102.4 && frame.width == 819.2)
        precondition(pixelY(frame.minY) == 1157 && pixelY(frame.maxY) == 1703)
        let short = Editing.newZone(pageHeight: 480, windowHeight: 1366)
        precondition(short.midY == 0.5 && short.maxY <= 1)
        precondition(Editing.newZone(pageHeight: 0, windowHeight: 0) == short)
        for handle in Editing.Handle.allCases {
            precondition(Editing.handle(at: handle.point(in: frame), in: frame) == handle)
        }
        precondition(Editing.handle(at: CGPoint(x: frame.midX, y: frame.midY), in: frame) == nil)
        let halves = Editing.split(box, in: size)!
        precondition(halves.count == 2 && halves[0].minY == box.minY && halves[1].maxY == box.maxY)
        precondition(pixelY(halves[0].maxY * size.height) == 1428)
        precondition(pixelY(halves[1].minY * size.height) == 1438)
        precondition(Editing.split(box, in: CGSize(width: 100, height: 200)) == nil)

        // Deltas in points from the lower half move and bottom-right drag.
        let moved = Editing.drag(halves[1], handle: nil, by: CGSize(width: 26, height: 146), in: size)
        let resized = Editing.drag(moved, handle: .bottomRight, by: CGSize(width: -110, height: 118), in: size)
        let result = Editing.frame(resized, in: size)
        precondition(abs(result.minX - 128.4) < 0.001 && abs(result.width - 709.2) < 0.001)
        precondition(resized.origin == moved.origin && moved.size == halves[1].size)
        precondition(pixelY(result.minY) == 1730)
        precondition(abs(result.height - 250.6) < 0.001)
        for handle: Editing.Handle? in [nil] + Editing.Handle.allCases.map({ Optional($0) }) {
            for x in [-2048, 0, 2048] {
                for y in [-3000, 0, 3000] {
                    let rect = Editing.drag(box, handle: handle, by: CGSize(width: x, height: y), in: size)
                    precondition(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1)
                    precondition(rect.width > 0 && rect.height > 0)
                    if handle == nil { precondition(rect.size == box.size) }
                }
            }
        }
        var zones = [resized]
        precondition(Editing.insert(halves[0], into: &zones) == 0)
        let later = halves[0].offsetBy(dx: 0.05, dy: 0)
        precondition(Editing.insert(later, into: &zones) == 1)
        precondition(zones == [halves[0], later, resized])
        print("PASS: Reflow toolbar translation and limits, handle hit testing, split, drag, resize, edge limits and zone order")
    }
}
