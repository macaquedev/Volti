import Foundation
import Observation

/// Horizontal dimensions use viewport widths. Rectangles are relative to the original paper.
struct ReflowLayout {
    struct Zone: Identifiable {
        struct ID: Hashable {
            let page: Int
            let index: Int
        }

        let id: ID
        let rect: CGRect
        let start: CGFloat
        let end: CGFloat

        func size(viewportWidth: CGFloat, aspect: CGFloat) -> CGSize {
            let width = (end - start) * viewportWidth
            return CGSize(width: width, height: width * rect.height / (rect.width * aspect))
        }
    }

    private let strip: [Zone]
    let extent: CGFloat
    let scale: CGFloat
    var isEmpty: Bool { strip.isEmpty }

    init(zones: [Int: [CGRect]], zoom: CGFloat) {
        var result: [Zone] = []
        var x: CGFloat = 0
        scale = min(3, max(1, zoom))
        let paper = CGRect(x: 0, y: 0, width: 1, height: 1)
        for page in zones.keys.sorted() where page >= 0 {
            for (index, box) in (zones[page] ?? []).enumerated() where box.width > 0 && box.height > 0 {
                let rect = box.intersection(paper)
                guard !rect.isEmpty else { continue }
                let next = x + rect.width * scale
                result.append(Zone(id: .init(page: page, index: index), rect: rect, start: x, end: next))
                x = next
            }
        }
        strip = result
        extent = max(0, x - 1)
    }

    func firstZone(from page: Int) -> Zone? {
        let index = firstIndex { $0.id.page >= page }
        return index < strip.count ? strip[index] : nil
    }

    func start(of page: Int) -> CGFloat {
        guard let first = firstZone(from: page), first.id.page == page else { return 0 }
        return first.start
    }

    func clamped(_ offset: CGFloat) -> CGFloat {
        min(extent, max(0, offset))
    }

    private func firstIndex(where matches: (Zone) -> Bool) -> Int {
        var lower = 0, upper = strip.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if matches(strip[mid]) { upper = mid } else { lower = mid + 1 }
        }
        return lower
    }

    func page(at offset: CGFloat, seeking: Bool = false) -> Int? {
        let x = clamped(offset)
        // After seeking to an exact boundary, the outgoing page owns
        // the thumb until motion resumes. The last stop must be reachable.
        let includeEdge = seeking && x < extent
        let index = firstIndex { includeEdge ? $0.end >= x : $0.end > x }
        return index < strip.count ? strip[index].id.page : nil
    }

    func visible(at offset: CGFloat) -> ArraySlice<Zone> {
        let start = firstIndex { $0.end > offset - Self.step }
        return strip[start...].prefix { $0.start < offset + 1 + Self.step }
    }

    // Two measured 348 px wide turns shift the end barline by 230 px each.
    private static let step: CGFloat = 0.66

    func stepped(from offset: CGFloat, forward: Bool) -> CGFloat {
        clamped(offset + (forward ? Self.step : -Self.step))
    }

    static func distance(speed: Double, seconds: Double, width: CGFloat) -> CGFloat {
        // Approximately 263 pt/s at three quarters on the speed slider.
        let pointsPerSecond = 8 + 340 * min(1, max(0, speed))
        return CGFloat(pointsPerSecond * seconds) / max(1, width)
    }
}

/// A seek can target a blank or not-yet-detected physical page. Keep that
/// intent distinct from the clamped offset used to draw a partial strip.
@MainActor
@Observable
final class ReflowViewport {
    private(set) var layout = ReflowLayout(zones: [:], zoom: 1)
    private(set) var page = 0
    private(set) var position: CGFloat = 0
    @ObservationIgnored private var anchor: Int?
    @ObservationIgnored private var offsetInPage: CGFloat = 0

    func update(zones: [Int: [CGRect]], zoom: CGFloat) {
        let updated = ReflowLayout(zones: zones, zoom: zoom)
        // Changing magnification returns to the first system of the page.
        // Detection of preceding pages must not reset progress within it.
        if updated.scale != layout.scale { offsetInPage = 0 }
        layout = updated
        reposition()
    }

    // Opening a blank page displays the strip from its start but retains
    // the original physical page for the editor and the Close button.
    func open(_ target: Int) {
        page = target
        anchor = nil
        offsetInPage = 0
        reposition()
    }

    func seek(_ target: Int) {
        guard let first = layout.firstZone(from: target) else { return }
        anchor = first.id.page
        offsetInPage = 0
        reposition()
    }

    private func reposition() {
        position = layout.clamped(layout.start(of: anchor ?? page) + offsetInPage)
        if anchor != nil, let current = layout.page(at: position, seeking: offsetInPage == 0) {
            page = current
        }
    }

    func move(to offset: CGFloat) {
        let next = layout.clamped(offset)
        guard next != position, let current = layout.page(at: next) else { return }
        position = next
        if current != page { page = current }
        anchor = current
        offsetInPage = next - layout.start(of: current)
    }
}
