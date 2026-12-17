import Foundation

@main
enum ReflowControlChecks {
    static func main() {
        var scale = 1.6
        for _ in 0..<3 { scale = ReflowScale.adjust(scale, by: -1) }
        precondition(scale == 1 && ReflowScale.adjust(scale, by: -1) == 1)
        for _ in 0..<10 { scale = ReflowScale.adjust(scale, by: 1) }
        precondition(scale == 3 && ReflowScale.adjust(scale, by: 1) == 3)

        let track = ReflowTrack(width: 1024, count: 4)
        precondition(track.steps == 21)
        precondition((0...track.steps).filter(track.isPage) == [0, 7, 14, 21])
        precondition(abs(track.thumb(1) - 348) < 0.5)
        for width: CGFloat in [320, 600, 1024, 1366] {
            for count in [1, 2, 4, 53, 5000] {
                let track = ReflowTrack(width: width, count: count)
                precondition(track.steps < Int(width / 40))
                precondition(track.page(at: -1) == 0 && track.page(at: width + 1) == count - 1)
                for page in 0..<count {
                    precondition(track.page(at: track.thumb(page)) == page)
                }
            }
        }
        print("PASS: Reflow zoom steps, four-page reference and bounded physical seek")
    }
}
