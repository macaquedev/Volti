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
        print("All 64 PDF annotation masks and internal link geometry passed")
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
