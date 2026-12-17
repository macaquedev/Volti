import Foundation

@main
struct ReflowDetectionChecks {
    static func main() async throws {
        try checkStaffPlacement()
        let width = 1224, height = 1584
        let white = [UInt8](repeating: 255, count: width * height)
        var pixels = white
        func fill(_ xs: Range<Int>, _ ys: Range<Int>, gray: UInt8 = 0) {
            for y in ys where y < height {
                for x in xs { pixels[y * width + x] = gray }
            }
        }
        func staff(_ y: Int, notes: Bool) {
            for i in 0..<5 {
                let line = y + i * 12
                fill(63..<1161, line..<(line + 2))
            }
            if notes {
                for x in stride(from: 39, to: 1150, by: 110) {
                    fill(x..<(x + 10), (y + 15)..<(y + 22))
                }
            }
        }
        func detect() throws -> [CGRect] {
            try ReflowDetector.zones(pixels, width: width, height: height)
        }
        func checkBlank() throws {
            let zones = try detect()
            precondition(zones.isEmpty)
        }
        try checkBlank()
        for i in 0..<9 { staff(175 + 172 * i, notes: false) }
        try checkBlank()
        pixels = white
        let paperHeight = 2048.0 * 792 / 612
        for i in 0..<5 { staff(603 + 184 * i, notes: true) }
        try checkBlank()
        // The selected dark header runs from y=64 to 912 on the 2048px
        // editor. Reversed lettering does not split it into multiple zones.
        fill(0..<width, 0..<501)
        fill(380..<570, 207..<245, gray: 255)
        let headers = try detect()
        precondition(headers.count == 1)
        let header = headers[0]
        precondition(header.minX == 0 && header.minY == 0 && header.width == 1)
        precondition(abs(header.height * paperHeight - 848) < 0.01)

        // Thin rules, gray backgrounds, inset blocks and dark pages do not qualify.
        pixels = white
        fill(0..<width, 0..<4)
        fill(0..<width, 100..<300)
        try checkBlank()
        fill(0..<width, 0..<501, gray: 160)
        try checkBlank()
        fill(1..<(width - 1), 0..<501)
        try checkBlank()
        fill(0..<width, 0..<height)
        try checkBlank()

        // Five pairs with note heads, clefs, and barlines. Without the
        // connectors these are isolated staves, even with ink in every row.
        pixels = white
        for i in 0..<5 {
            let y = 169 + 278 * i
            staff(y, notes: true)
            staff(y + 102, notes: true)
            fill(92..<99, (y - 18)..<y)
            fill(106..<110, (y + 152)..<(y + 159))
            for row in (y + 50)..<(y + 102) {
                let x = row.isMultiple(of: 2) ? 224 : 656
                fill(x..<(x + 3), row..<(row + 1))
            }
        }
        try checkBlank()
        for i in 0..<5 {
            let y = 169 + 278 * i
            fill(63..<66, y..<(y + 152))
        }
        let systems = try detect()
        precondition(systems.count == 5)
        // Compare with the recorded editor on a 2048px wide letter page.
        for (i, rect) in systems.enumerated() {
            precondition(abs(rect.minX * 2048 - 56) < 0.01 && abs(rect.maxX * 2048 - 1952) < 0.01)
            precondition(abs(rect.minY * paperHeight + 64 - CGFloat(312 + 464 * i)) < 0.01)
            precondition(abs(rect.height * paperHeight - 312) < 0.01)
        }
        // A header precedes, and never replaces, connected systems.
        fill(0..<width, 0..<100)
        let mixed = try detect()
        precondition(mixed.first?.minY == 0 && mixed.dropFirst().elementsEqual(systems))
        do {
            _ = try ReflowDetector.zones([], width: 2, height: 2)
            preconditionFailure("Invalid sample accepted")
        } catch CocoaError.fileReadCorruptFile {}
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ReflowDetector.zones(white, width: width, height: height)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancellation ignored")
        } catch is CancellationError {}
        let cancelledPlacement = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try StaffPlacement(white, width: width, height: height)
        }
        do {
            _ = try await cancelledPlacement.value
            preconditionFailure("Cancelled lookup still built an index")
        } catch is CancellationError {}
        print("Reflow detection passed blank, isolated, connected, dark header, mixed, grid bounds, invalid input and cancellation checks")
    }

    private static func checkStaffPlacement() throws {
        // The synthetic tiled page was 1208 pixels across at (840, 64).
        let width = 1208, height = 1563
        var pixels = [UInt8](repeating: 255, count: width * height)
        func draw(_ lines: [Int], from left: Int = 60, to right: Int = 1148) {
            for y in lines {
                for row in (y - 65)...(y - 64) {
                    for x in left..<right { pixels[row * width + x] = 45 }
                }
            }
        }
        for y in [408, 584, 760, 935, 1110, 1286] {
            draw((0..<5).map { y + 12 * $0 })
        }
        draw([1460, 1472, 1484, 1496, 1508], from: 100, to: 550)
        draw([1460, 1472, 1484, 1496, 1508, 1520], from: 710, to: 1130)
        draw([212, 224, 237, 239, 260])
        let placement = try StaffPlacement(pixels, width: width, height: height)
        let unit = AnnotationSpace.width / CGFloat(width)
        func tap(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: (x * 4 - 840) * unit, y: (y * 4 - 64) * unit)
        }
        func check(_ a: CGPoint, _ b: CGPoint, _ tops: [CGFloat]) {
            let spans = placement.lookup(from: a, to: b)
            precondition(spans.count == tops.count)
            for (span, top) in zip(spans, tops) {
                precondition(abs(span.lowerBound / unit + 64 - top) < 0.001)
                precondition(abs(span.upperBound / unit + 64 - top - 48) < 0.001)
            }
        }
        check(tap(259, 126), tap(428, 186), [584])
        check(tap(262, 145), tap(261, 164), [584])
        check(tap(334, 84), tap(372, 273), [408, 584, 760, 935])
        check(tap(390, 360), tap(309, 278), [1110, 1286])
        check(tap(470, 352), tap(274, 385), [1460])
        check(tap(334, 110), tap(372, 241), [584, 760]) // Partial staves at both ends.
        for (a, b) in [(tap(274, 122), tap(321, 138)), (tap(433, 151), tap(405, 155)),
                       (tap(350, 127), tap(352, 144)), (tap(289, 200), tap(289, 200)),
                       (tap(274, 352), tap(470, 385)), (tap(260, 44), tap(281, 72)),
                       (tap(211, 126), tap(211, 186)), (tap(290, 126), tap(520, 186))] {
            precondition(placement.lookup(from: a, to: b).isEmpty)
        }
        for (w, h) in [(width, height + 1), (0, 8), (1225, 2), (1, 1801), (Int.max, 1)] {
            precondition((try? StaffPlacement(pixels, width: w, height: h)) == nil)
        }
        print("Repeat bars passed one and multiple staves, reverse drag, local support and manual fallback")
    }
}
