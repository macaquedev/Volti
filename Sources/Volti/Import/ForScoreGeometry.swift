import Foundation

/// forScore draws every page on a fixed canvas and aspect-fits the PDF page (crop box, rotation
/// applied) in the centre. Text annotation origins are fractions of that canvas; sizes are points.
struct ForScoreCanvas: Sendable {
    static let pointSize = CGSize(width: 1366, height: 1786)
    static let pixelsPerPoint: CGFloat = 2
    private static let textInset: CGFloat = 8
    private static let averageGlyphWidth: CGFloat = 0.55

    let page: CGSize

    func fittedRect(in canvas: CGSize) -> CGRect {
        let scale = min(canvas.width / page.width, canvas.height / page.height)
        let size = CGSize(width: page.width * scale, height: page.height * scale)
        return CGRect(x: (canvas.width - size.width) / 2, y: (canvas.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// Centre and font size of an annotation in Volti page space. forScore stores the text box's
    /// top-left corner and left-aligns the text inside it, whereas Volti centres text on a point.
    func placement(of annotation: ForScoreTextAnnotation) -> (x: Double, y: Double, size: Double) {
        let canvas = Self.pointSize
        let fitted = fittedRect(in: canvas)
        let widest = annotation.text.split(separator: "\n", omittingEmptySubsequences: false).map(\.count).max() ?? 0
        let textWidth = CGFloat(widest) * CGFloat(annotation.fontSize) * Self.averageGlyphWidth
        let centreX = CGFloat(annotation.originX) * canvas.width + Self.textInset + textWidth / 2
        let centreY = CGFloat(annotation.originY) * canvas.height + CGFloat(annotation.height) / 2
        let toPageSpace = AnnotationSpace.width / fitted.width
        return (
            Double((centreX - fitted.minX) * toPageSpace),
            Double((centreY - fitted.minY) * toPageSpace),
            annotation.fontSize * Double(toPageSpace))
    }

    static func hex(forColourNamed name: String) -> String {
        colours[name.lowercased()] ?? colours["black"]!
    }

    private static let colours: [String: String] = [
        "black": "#000000", "white": "#FFFFFF", "red": "#DB1A1A", "blue": "#1A33D9", "green": "#1F9E3F",
        "orange": "#F28C1A", "yellow": "#F2D91A", "purple": "#8C33BF", "pink": "#F26B9E", "brown": "#8C5A2E",
        "gray": "#808080", "grey": "#808080", "cyan": "#1AB8D9", "magenta": "#D91AB8", "teal": "#1A9E9E",
    ]
}
