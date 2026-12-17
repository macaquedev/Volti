import Foundation

@main
enum LinkSizeChecks {
    static func main() {
        precondition(ViewingOptions().linkSize == .medium)
        precondition(LinkSize.current(rawValue: nil, legacyLarge: false) == .medium)
        precondition(LinkSize.current(rawValue: nil, legacyLarge: true) == .large)
        precondition(LinkSize.current(rawValue: -1, legacyLarge: false) == .medium)
        precondition(LinkSize.current(rawValue: Int.max, legacyLarge: true) == .large)
        let sizes = LinkSize.allCases
        precondition(sizes.map(\.title) == ["Small", "Medium", "Large", "Extra large"])
        precondition(sizes.map(\.previewDiameter) == [69, 83, 99, 113])
        for (index, size) in sizes.enumerated() {
            for legacy in [false, true] {
                precondition(LinkSize.current(rawValue: index, legacyLarge: legacy) == size)
            }
        }
        for width: CGFloat in [320, 470, 768, 1024, 1366] {
            let markers = sizes.map { $0.diameter(forPageWidth: width) }
            precondition(zip(markers, markers.dropFirst()).allSatisfy { $0 < $1 })
        }
        precondition(sizes.map { $0.diameter(forPageWidth: 1024) } == [71, 85, 101, 115])
        precondition(LinkSize.medium.diameter(forPageWidth: 512) == 42.5)
        precondition(LinkSize.medium.diameter(forPageWidth: 320) == 34)
        precondition(LinkSize.medium.diameter(forPageWidth: 1366) == 88)
        precondition(LinkSize.medium.placementDiameter == 40)
        checkPageStrip()
        print("PASS: marker sizes, legacy fallback, explicit choices and invalid values")
    }

    private static func checkPageStrip() {
        // The strip represents an Item's physical pages. Every dot stays tappable,
        // even in a narrow column or when the active dot is at either end.
        for count in 1...4 {
            let pages = 7..<(7 + count)
            for page in pages {
                for width: CGFloat in [120, 470] {
                    let strip = LinkPageStrip(pages: pages, page: page, width: width)
                    precondition(strip.visible == pages && strip.pitch * CGFloat(count) <= width)
                    for (index, physical) in pages.enumerated() {
                        let x = strip.pitch * (CGFloat(index) + 0.5)
                        precondition(strip.destination(at: x, start: page, translation: 0) == physical)
                    }
                }
            }
        }

        // Four-page reference, right column centered at 761 pt. Tap first, third,
        // third again, drag third to first, then tap fourth.
        let strip = LinkPageStrip(pages: 0..<4, page: 1, width: 470)
        let left = 761 - strip.pitch * 2
        var page = 1
        var point: CGPoint? = .zero
        for (x, dx, expected) in [(688, 0, 0), (785, 0, 2), (785, 0, 2), (686, -98, 0), (836, 0, 3)] {
            let target = strip.destination(at: CGFloat(x) - left, start: page, translation: CGFloat(dx))
            precondition(target == expected)
            strip.seek(to: expected, page: &page, point: &point)
            precondition(page == expected && point == nil)
        }
        precondition(strip.destination(at: 638 - left, start: 3, translation: 0) == nil)
        point = .zero
        strip.seek(to: 3, page: &page, point: &point)
        precondition(point == .zero)
        strip.seek(to: 1, page: &page, point: &point)
        strip.seek(to: 3, page: &page, point: &point)
        precondition(point == nil && page == 3)

        // Swipe on paper turns a page. Dragging from the marker moves it instead.
        let marker = CGPoint(x: 766, y: 648)
        let turn = LinkPageStrip.swipeStep(start: CGPoint(x: 782, y: 742),
                                          translation: CGSize(width: -192, height: 0), marker: marker, diameter: 40)
        precondition(turn == 1)
        let move = LinkPageStrip.swipeStep(start: CGPoint(x: 762, y: 646),
                                          translation: CGSize(width: 132, height: 88), marker: marker, diameter: 40)
        precondition(move == nil)
        precondition(LinkPageStrip.swipeStep(start: .zero, translation: CGSize(width: 160, height: 1),
                                             marker: nil, diameter: 40) == -1)
        point = marker
        strip.seek(to: 4, page: &page, point: &point)
        precondition(point == marker && page == 3)

        let long = LinkPageStrip(pages: 12..<70, page: 32, width: 470)
        precondition(long.visible == 31..<34)
        precondition(long.destination(at: 0, start: 32, translation: -900) == 12)
        precondition(long.destination(at: 50, start: 32, translation: 120) == 36)
        precondition(long.destination(at: 150, start: 32, translation: 1500) == 69)
        let empty = LinkPageStrip(pages: 0..<0, page: 0, width: 470)
        precondition(empty.destination(at: 0, start: 0, translation: 0) == nil)
        print("PASS: link strip taps, drag, page-specific markers, physical ranges and long-score scrubbing")
    }
}
