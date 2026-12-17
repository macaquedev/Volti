import SwiftUI
import CoreText

/// Music-specific property icons, shared by the picker and all metadata labels.
/// Render once as small template images so they take the surrounding tint.
extension MetadataPropertyDraft.Artwork {
    var width: CGFloat {
        switch self {
        case .clefBook, .noteBook: 21
        case .pencil: 24
        case .amplifier: 26
        case .replay: 27
        }
    }

    var image: Image {
        switch self {
        case .clefBook: Self.clefBookImage
        case .noteBook: Self.noteBookImage
        case .pencil: Self.pencilImage
        case .amplifier: Self.amplifierImage
        case .replay: Self.replayImage
        }
    }

    private static func template(_ icon: Self, height: CGFloat, draw: (CGContext) -> Void) -> Image {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        let size = CGSize(width: icon.width * 0.6, height: height * 0.6)
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let c = renderer.cgContext
            c.scaleBy(x: 0.6, y: 0.6)
            c.setLineWidth(2)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            draw(c)
        }
        return Image(uiImage: rendered.withRenderingMode(.alwaysTemplate))
    }

    private static let clefBookImage = book(.clefBook)
    private static let noteBookImage = book(.noteBook)

    private static func book(_ icon: Self) -> Image {
        template(icon, height: 27) { c in
            c.move(to: CGPoint(x: 19, y: 3))
            c.addQuadCurve(to: CGPoint(x: 20, y: 5), control: CGPoint(x: 20, y: 3))
            c.addLine(to: CGPoint(x: 20, y: 23))
            c.addQuadCurve(to: CGPoint(x: 17, y: 26), control: CGPoint(x: 20, y: 26))
            c.addLine(to: CGPoint(x: 5, y: 26))
            c.strokePath()
            c.saveGState()
            c.concatenate(CGAffineTransform(a: 1, b: -0.15, c: 0, d: 1, tx: 0, ty: 3))
            c.addPath(CGPath(roundedRect: CGRect(x: 1, y: 1, width: 15, height: 21),
                             cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.strokePath()
            c.restoreGState()

            if icon == .clefBook {
                let font = StampFonts.font(named: "Bravura", size: 8)
                var character: UniChar = 0xE050
                var glyph: CGGlyph = 0
                guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
                      let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return }
                let box = path.boundingBoxOfPath
                c.translateBy(x: 8.5 - box.midX, y: 13 + box.midY)
                c.scaleBy(x: 1, y: -1)
                c.addPath(path)
                c.fillPath()
            } else {
                c.move(to: CGPoint(x: 6, y: 17))
                c.addLine(to: CGPoint(x: 6, y: 10))
                c.addLine(to: CGPoint(x: 12, y: 8))
                c.addLine(to: CGPoint(x: 12, y: 15))
                c.setLineWidth(1.2)
                c.strokePath()
                for point in [CGPoint(x: 5, y: 17), CGPoint(x: 11, y: 15)] {
                    c.fillEllipse(in: CGRect(x: point.x - 1.7, y: point.y - 1.4, width: 3.4, height: 2.8))
                }
            }
        }
    }

    private static let pencilImage = template(.pencil, height: 25) { c in
        c.move(to: CGPoint(x: 1, y: 24))
        c.addLine(to: CGPoint(x: 23, y: 24))
        c.translateBy(x: 2, y: 20)
        c.rotate(by: -.pi / 4)
        c.addLines(between: [CGPoint.zero, CGPoint(x: 5, y: -3), CGPoint(x: 23, y: -3),
                             CGPoint(x: 23, y: 3), CGPoint(x: 5, y: 3)])
        c.closePath()
        for x: CGFloat in [5, 18] {
            c.move(to: CGPoint(x: x, y: -3))
            c.addLine(to: CGPoint(x: x, y: 3))
        }
        c.setLineWidth(1.6)
        c.strokePath()
    }

    private static let amplifierImage = template(.amplifier, height: 23) { c in
        c.addPath(CGPath(roundedRect: CGRect(x: 8, y: 1, width: 10, height: 6),
                         cornerWidth: 2, cornerHeight: 2, transform: nil))
        c.addPath(CGPath(roundedRect: CGRect(x: 1, y: 5, width: 24, height: 17),
                         cornerWidth: 3, cornerHeight: 3, transform: nil))
        c.strokePath()
        c.fill(CGRect(x: 1, y: 5, width: 24, height: 9))
        c.setBlendMode(.clear)
        for x in [4, 10, 16, 22] {
            c.fillEllipse(in: CGRect(x: CGFloat(x) - 1.75, y: 7.75, width: 3.5, height: 3.5))
        }
    }

    private static let replayImage = template(.replay, height: 24) { c in
        c.addArc(center: CGPoint(x: 15, y: 12), radius: 11, startAngle: .pi * 0.84,
                 endAngle: .pi, clockwise: true)
        c.addLines(between: [CGPoint(x: 1, y: 9), CGPoint(x: 4, y: 13), CGPoint(x: 8, y: 9)])
        c.strokePath()
        c.addLines(between: [CGPoint(x: 12, y: 8), CGPoint(x: 19, y: 12), CGPoint(x: 12, y: 16)])
        c.fillPath()
    }
}
