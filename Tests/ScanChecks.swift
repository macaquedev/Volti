import Foundation

@main
struct ScanChecks {
    static func main() {
        precondition(ScanPage.filename("    Sonata.PDF ") == "Sonata")
        for rejected in ["", " .pdf", "../score", ".hidden", "bad:name", "one\ntwo", String(repeating: "a", count: 252)] {
            precondition(ScanPage.filename(rejected) == nil)
        }
        // Vision can return a valid rectangle entirely below the initial diagonal.
        let detected = [CGPoint(x: 0.55, y: 0.55), CGPoint(x: 0.95, y: 0.55),
                        CGPoint(x: 0.95, y: 0.95), CGPoint(x: 0.55, y: 0.95)]
        precondition(ScanCorners(points: detected)?.points == detected)
        precondition(ScanCorners(points: Array(detected.reversed())) == nil)
        precondition(ScanCorners(points: []) == nil)
        let original = Data([1, 2, 3])
        var page = ScanPage(original: original)
        page.corners.move(0, to: CGPoint(x: 0.25, y: 0.125))
        let crop = page.corners
        page.corners.move(0, to: CGPoint(x: CGFloat.nan, y: 0))
        precondition(page.corners == crop)
        page.corners.move(0, to: CGPoint(x: 1, y: 1))
        precondition(page.corners == crop)
        page.rotate(clockwise: true)
        precondition(page.turns == 1 && page.corners.points[1] == CGPoint(x: 0.875, y: 0.25))
        page.rotate(clockwise: false)
        precondition(page.turns == 0 && page.corners == crop && page.original == original)
        print("Scan filenames, crop validity and reversible rotation passed")
    }
}
