import Foundation

@main
struct ReflowDetectionChecks {
    static func main() async throws {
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
        print("Reflow detection passed blank, isolated, connected, dark header, mixed, grid bounds, invalid input and cancellation checks")
    }
}
