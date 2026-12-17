import Foundation

@main
struct PDFVisibilityChecks {
    static func main() {
        typealias Mask = PDFAnnotationVisibility
        let categories: [(Mask, [String?])] = [
            (.drawings, ["Ink", "/Ink"]),
            (.hyperlinks, ["Link"]),
            (.text, ["Text", "FreeText"]),
            (.shapes, ["Line", "Square", "Circle", "Polygon", "PolyLine"]),
            (.markup, ["Highlight", "Underline", "Squiggly", "StrikeOut"]),
            (.other, ["Stamp", "Widget", "Sound", "Popup", "Unknown", "", nil])
        ]
        // Bit positions are persisted and follow the visible settings rows.
        precondition(Mask.all.rawValue == 63)
        for (index, pair) in categories.enumerated() {
            precondition(pair.0.rawValue == 1 << index)
            for raw in 0...63 {
                let mask = Mask(rawValue: raw)
                for name in pair.1 {
                    precondition(mask.shows(name) == (raw & (1 << index) != 0))
                }
            }
        }
        checkLink()
        checkHalfTurnLinks()
        checkDividerEdge()
        checkMarkerDrag()
        checkAnnotationTurn()
        print("All 64 PDF annotation masks and internal link geometry passed")
    }

    private static func checkAnnotationTurn() {
        // The 420 pt tile leaves 604 pt of paper. Entry preserves the reading
        // position, while subsequent pages clear the 96 pt top annotation bar.
        func portrait(width: CGFloat) -> SpreadLayout {
            SpreadLayout(container: CGSize(width: width, height: 1334), options: .init(),
                         isHalfStep: false, viewport: CGSize(width: width, height: 1366))
        }
        var layout = portrait(width: 604)
        let aspect: CGFloat = 612.0 / 792
        let entry = layout.geometry(aspects: [aspect])
        precondition(entry.frames[0].minY == 0)
        layout.annotationTopClearance = 96
        let next = layout.geometry(aspects: [aspect])
        precondition(next.frames == [entry.frames[0].offsetBy(dx: 0, dy: 96)])
        precondition(next.offset == entry.offset && next.content == entry.content)
        precondition(layout.geometry(aspects: [aspect], anchor: .bottom) == next)
        layout.annotationTopClearance = 0
        precondition(layout.geometry(aspects: [aspect]) == entry)

        // Full-width portrait has no spare height. A turn must not push its
        // footer off screen, create a new scroll range or change page scale.
        layout = portrait(width: 1024)
        let wide = layout.geometry(aspects: [aspect])
        layout.annotationTopClearance = 96
        precondition(layout.geometry(aspects: [aspect]) == wide)
    }

    private static func checkMarkerDrag() {
        // Drag points come from the unzoomed slot. The finger, not the
        // original grab offset or the ring radius, determines the new center.
        let size = CGSize(width: 1024, height: 1366)
        let slot = CGRect(origin: .zero, size: size)
        let spread = SpreadGeometry(content: size, frames: [slot], offset: .zero, scrollsVertically: false)
        var frame = PageFrame(physical: 1, region: PageCrop.full, angle: 0, aspect: 0.75, isSplit: false)
        func destination(_ point: CGPoint) -> CGPoint? {
            spread.visibleUnitPoint(point, on: 0).flatMap { frame.paperPoint(at: $0) }
        }
        let edge = CGPoint(x: 6, y: 706)
        precondition(destination(edge) == CGPoint(x: 6 / size.width, y: 706 / size.height))
        precondition(destination(CGPoint(x: -1, y: 706)) == nil)
        frame.region = CGRect(x: -0.1, y: 0.5, width: 1.2, height: 0.5)
        frame.angle = -4
        frame.isSplit = true
        precondition(destination(edge) == nil) // blank padding
        let local = CGPoint(x: 328, y: 846)
        let page = destination(local)!
        precondition(frame.shows(page: 1, x: page.x, y: page.y))
        let view = frame.viewPoint(x: page.x, y: page.y)
        precondition(abs(view.x * size.width - local.x) < 1e-8)
        precondition(abs(view.y * size.height - local.y) < 1e-8)
    }

    private static func checkHalfTurnLinks() {
        let size = CGSize(width: 1024, height: 1366)
        let layout = SpreadLayout(container: size, options: .init(halfPageTurns: true), isHalfStep: true)
        var spread = layout.geometry(aspects: [0.75, 0.75])
        let paper = CGRect(x: 0, y: 0, width: 600, height: 800)
        let frame = PageFrame(physical: 4, region: PageCrop.full, angle: 0, aspect: 0.75, isSplit: false)

        // Both sheets have links at the same coordinates. Only the incoming
        // page owns the top, and only the outgoing page owns the bottom.
        func target(at fraction: CGFloat, linkedSlots: [Int]) -> Int? {
            for index in spread.frames.indices {
                let slot = spread.frames[index]
                let local = CGPoint(x: slot.width / 2, y: slot.height * fraction)
                guard let unit = spread.visibleUnitPoint(local, on: index), linkedSlots.contains(index) else { continue }
                let area = CGRect(x: 280, y: paper.height * (1 - fraction) - 10, width: 40, height: 20)
                let link = PDFInternalLink(bounds: area, paper: paper, target: index + 5)!
                if let page = PDFInternalLink.target(in: [link], frame: frame, at: unit) { return page }
            }
            return nil
        }
        precondition(target(at: 0.25, linkedSlots: [0, 1]) == 6)
        precondition(target(at: 0.25, linkedSlots: [0]) == nil)
        precondition(target(at: 0.75, linkedSlots: [0, 1]) == 5)
        precondition(target(at: 0.75, linkedSlots: [1]) == nil)
        precondition(spread.visibleUnitPoint(CGPoint(x: -1, y: 120), on: 1) == nil)
        spread = layout.geometry(aspects: [0.75, 0.75], dividerFraction: 0.8)
        precondition(target(at: 0.75, linkedSlots: [0, 1]) == 6)
        precondition(target(at: 0.75, linkedSlots: [0]) == nil)
        spread = layout.geometry(aspects: [0.75, 0.75], dividerFraction: 0.2)
        precondition(target(at: 0.25, linkedSlots: [0, 1]) == 5)
        precondition(target(at: 0.25, linkedSlots: [1]) == nil)
        let full = SpreadLayout(container: size, options: .init(), isHalfStep: false).geometry(aspects: [0.75])
        precondition(full.visibleUnitPoint(.zero, on: 0) == .zero)
    }

    private static func checkDividerEdge() {
        let slot = CGRect(x: 40, y: 25, width: 920, height: 1200)
        var spread = SpreadGeometry(content: CGSize(width: 1000, height: 1400),
                                    frames: [slot, slot], offset: .zero, scrollsVertically: false, divider: 625)
        let frame = PageFrame(physical: 2, region: PageCrop.full, angle: 0, aspect: 920.0 / 1200, isSplit: false)
        let link = PDFInternalLink(bounds: CGRect(x: 742, y: 580, width: 80, height: 40),
                                   paper: CGRect(origin: .zero, size: slot.size), target: 3)!
        func target(at y: CGFloat, on index: Int) -> Int? {
            guard let unit = spread.visibleUnitPoint(CGPoint(x: 782, y: y), on: index) else { return nil }
            return PDFInternalLink.target(in: [link], frame: frame, at: unit)
        }

        // One PDF link rectangle crosses the divider. Both halves would hit
        // the raw link, but only each slot's own visible portion can route it.
        precondition(target(at: 590, on: 0) == nil && target(at: 590, on: 1) == 3)
        precondition(target(at: 600, on: 0) == 3 && target(at: 600, on: 1) == nil)
        precondition(target(at: 610, on: 0) == 3 && target(at: 610, on: 1) == nil)

        // Marker masks use local rectangles, including when the centre belongs
        // to the hidden half. Moving the divider hides or reveals the same marker.
        let marker = CGRect(x: 806, y: 601, width: 32, height: 32)
        precondition(spread.visibleBounds(of: marker, on: 0) == CGRect(x: 0, y: 24, width: 32, height: 8))
        precondition(spread.visibleBounds(of: marker, on: 1) == CGRect(x: 0, y: 0, width: 32, height: 24))
        spread.divider = 645
        precondition(spread.visibleBounds(of: marker, on: 0).isEmpty)
        precondition(spread.visibleBounds(of: marker, on: 1) == CGRect(origin: .zero, size: marker.size))
        precondition(target(at: 610, on: 0) == nil && target(at: 610, on: 1) == 3)
    }

    private static func checkLink() {
        let paper = CGRect(x: 0, y: 0, width: 612, height: 792)
        let rect = CGRect(x: 43, y: 608, width: 377, height: 64)
        let link = PDFInternalLink(bounds: rect, paper: paper, target: 0)!
        precondition(link.paperBounds == rect)
        precondition(PDFInternalLink(bounds: rect.offsetBy(dx: 700, dy: 0), paper: paper, target: 1) == nil)
        var frame = PageFrame(physical: 3, region: PageCrop.full, angle: 0,
                              aspect: paper.width / paper.height, isSplit: false)
        let center = CGPoint(x: rect.midX / paper.width, y: 152 / paper.height)
        precondition(PDFInternalLink.target(in: [link], frame: frame, at: center) == 0)
        precondition(PDFInternalLink.target(in: [link], frame: frame, at: .zero) == nil)
        frame.angle = 17
        frame.region = CGRect(x: 0.1, y: 0, width: 0.8, height: 0.5)
        frame.isSplit = true
        let hit = frame.viewPoint(x: center.x, y: center.y)
        precondition(PDFInternalLink.target(in: [link], frame: frame, at: hit) == 0)
        frame.region.origin.y = 0.5
        precondition(PDFInternalLink.target(in: [link], frame: frame, at: hit) == nil)
    }
}
