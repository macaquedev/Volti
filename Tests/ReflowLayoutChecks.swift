import Foundation

@main
enum ReflowLayoutChecks {
    static func main() {
        let empty = ReflowLayout(zones: [1: []], zoom: 1)
        precondition(empty.extent == 0 && empty.page(at: 0) == nil && empty.visible(at: 0).isEmpty)

        // Blank first page and two hand-drawn zones. The editor's ordering wins within a page.
        let a = CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2)
        let b = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.2)
        let zones = [3: [a], 0: [], 1: [a, b]]
        let wide = ReflowLayout(zones: zones, zoom: 3)
        let start = wide.start(of: 3)
        precondition(abs(start - 4.8) < 0.001 && wide.page(at: start) == 3)
        precondition(wide.page(at: 0) == 1 && wide.page(at: 100) == 3)
        let second = wide.stepped(from: wide.stepped(from: 0, forward: true), forward: true)
        precondition(second == 1.32 && wide.stepped(from: second, forward: false) == 0.66)
        precondition(wide.stepped(from: 0, forward: false) == 0)
        precondition(wide.stepped(from: wide.extent, forward: true) == wide.extent)
        let compact = ReflowLayout(zones: zones, zoom: 1)
        precondition(compact.start(of: 4) == 0)
        precondition(compact.start(of: 3) == 1.6)
        precondition(compact.visible(at: 0).map(\.rect) == [a, b, a])
        precondition(abs(compact.visible(at: 0)[1].start * 1024 - 819.2) < 0.01)

        // Music page 2: each detected system is 1896 × 312 px on the 2048 px wide original.
        let system = CGRect(x: 56.0 / 2048, y: 0.1, width: 1896.0 / 2048, height: 312.0 / 2650)
        let music = ReflowLayout(zones: [1: Array(repeating: system, count: 5)], zoom: 1.6)
        let size = music.visible(at: 0).first!.size(viewportWidth: 1024, aspect: 2048.0 / 2650)
        precondition(abs(size.width - 1516.8) < 0.01 && abs(size.height - 249.6) < 0.01)
        let distance = ReflowLayout.distance(speed: 0.75, seconds: 1.7, width: 1024)
        precondition(abs(distance * 1024 - 447) < 1)

        checkViewport(system)
        let pages = Dictionary(uniqueKeysWithValues: (0..<1000).map { ($0, [a]) })
        let large = ReflowLayout(zones: pages, zoom: 1.25)
        precondition(large.extent == 999)
        for i in 0..<1000 {
            precondition(large.page(at: CGFloat(i)) == i)
            precondition(large.visible(at: CGFloat(i)).map(\.id.page) == Array(max(0, i-1)...min(999, i+1)))
        }
        print("PASS: Reflow page ordering, zone geometry, travel, bounds and 1,000-page viewport")
    }

    @MainActor
    private static func checkViewport(_ system: CGRect) {
        let reader = ReflowViewport()
        let systems = Array(repeating: system, count: 5)
        reader.open(3)
        reader.update(zones: [3: [], 1: systems], zoom: 1.6)
        precondition(reader.position == 0 && reader.page == 3)
        reader.seek(0)
        precondition(reader.page == 1 && reader.position == 0)
        for end in [283, 53] {
            reader.move(to: reader.layout.stepped(from: reader.position, forward: true))
            // The final barline sits about 3 px from the edge of the zone.
            let edge = reader.layout.visible(at: reader.position).first!.end
            precondition(abs((edge - reader.position) * 348 - 3 - CGFloat(end)) < 1)
            precondition(reader.page == 1)
        }
        reader.update(zones: [1: systems], zoom: 1.8)
        precondition(reader.position == 0 && reader.page == 1)

        // Seeking the header aligns it to the left edge. It takes over
        // the thumb on motion, and a seek past the last system does nothing.
        let header = CGRect(x: 0, y: 0, width: 1, height: 0.3)
        reader.update(zones: [1: systems, 2: [header], 3: []], zoom: 1.6)
        reader.seek(2)
        precondition(reader.page == 1 && reader.position == reader.layout.start(of: 2))
        reader.move(to: reader.position + 0.66)
        let end = reader.position
        reader.seek(3)
        precondition(reader.page == 2 && reader.position == end && end == reader.layout.extent)

        // Seek before the target or earlier pages have been detected.
        reader.open(3)
        reader.update(zones: [1: systems, 3: [system]], zoom: 1)
        precondition(reader.position == reader.layout.extent && reader.page == 3)
        reader.update(zones: [1: systems, 3: systems], zoom: 1)
        precondition(reader.position == reader.layout.start(of: 3))
        reader.move(to: reader.position + 0.4)
        reader.update(zones: [0: systems, 1: systems, 3: systems], zoom: 1)
        precondition(abs(reader.position - reader.layout.start(of: 3) - 0.4) < 0.0001 && reader.page == 3)
    }
}
