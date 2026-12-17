import CoreText
import UIKit

/// Music stamps as vector outlines, so the overlay, thumbnails and PDF appearance share one shape.
@MainActor
enum StampGeometry {
    private static let unit: CGFloat = 1000
    private static let augmentationDot: UniChar = 0xE1E7
    private static var outlines: [MusicGlyph: CGPath] = [:]

    /// Fills the stamp box, a square of side `box` centred on `centre`, in y-down coordinates.
    static func path(for glyph: MusicGlyph, centre: CGPoint, box: CGFloat) -> CGPath {
        let outline = outline(of: glyph)
        let ink = outline.boundingBoxOfPath
        let scale = glyph.scale * box / unit
        let target = CGPoint(x: centre.x + glyph.offset.x * box, y: centre.y + glyph.offset.y * box)
        let placement = CGAffineTransform(translationX: target.x, y: target.y)
            .scaledBy(x: scale * glyph.horizontalScale, y: -scale)
            .translatedBy(x: -ink.midX, y: -ink.midY)
        return outline.copy(using: [placement]) ?? outline
    }

    private static func outline(of glyph: MusicGlyph) -> CGPath {
        if let cached = outlines[glyph] { return cached }
        let path = CGMutablePath()
        switch glyph.font {
        case .drawn:
            path.addPath(drawnShape(glyph.text))
            outlines[glyph] = path
            return path
        case .timeSignature:
            path.addPath(timeSignature(glyph.text))
            outlines[glyph] = path
            return path
        case .ottava:
            let numeral = String(glyph.text.prefix(1)), letters = String(glyph.text.dropFirst())
            let pen = append(Array(numeral.utf16), font: serif(italic: false) as CTFont, at: .zero, to: path)
            append(Array(letters.utf16), font: serif(italic: true) as CTFont, at: CGPoint(x: pen, y: 0), to: path)
            outlines[glyph] = path
            return path
        default:
            break
        }
        let font = ctFont(glyph.font)
        let pen = append(Array(glyph.text.utf16), font: font, at: .zero, to: path)
        if let dot = glyph.dot {
            append([augmentationDot], font: font, at: CGPoint(x: pen + dot.x * unit, y: dot.y * unit), to: path)
        }
        outlines[glyph] = path
        return path
    }

    /// Returns the pen position after the last glyph.
    @discardableResult
    private static func append(_ characters: [UniChar], font: CTFont, at origin: CGPoint, to path: CGMutablePath) -> CGFloat {
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
        var advances = [CGSize](repeating: .zero, count: characters.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, characters.count)
        var pen = origin.x
        for (glyph, advance) in zip(glyphs, advances) {
            var placement = CGAffineTransform(translationX: pen, y: origin.y)
            if let shape = CTFontCreatePathForGlyph(font, glyph, &placement) { path.addPath(shape) }
            pen += advance.width
        }
        return pen
    }

    private static func ctFont(_ font: StampFont) -> CTFont {
        switch font {
        case .bravura: StampFonts.font(named: "Bravura", size: unit)
        case .leland: StampFonts.font(named: "Leland", size: unit)
        case .sans: UIFont.systemFont(ofSize: unit) as CTFont
        case .serif: serif(italic: false) as CTFont
        case .serifItalic, .ottava: serif(italic: true) as CTFont
        case .serifBold: UIFont(descriptor: UIFont.systemFont(ofSize: unit, weight: .bold).fontDescriptor.withDesign(.serif) ?? UIFont.systemFont(ofSize: unit).fontDescriptor, size: unit) as CTFont
        case .timeSignature: StampFonts.font(named: "Bravura", size: unit)
        case .drawn: UIFont.systemFont(ofSize: unit) as CTFont
        }
    }

    private static func timeSignature(_ text: String) -> CGPath {
        let font = StampFonts.font(named: "Bravura", size: unit)
        let parts = text.split(separator: "/").map(String.init)
        let result = CGMutablePath()
        for (index, part) in parts.enumerated() {
            let row = CGMutablePath()
            append(part.compactMap { $0.wholeNumberValue }.map { UniChar(0xE080 + $0) }, font: font, at: .zero, to: row)
            let box = row.boundingBoxOfPath
            let centre = CGPoint(x: box.midX, y: index == 0 ? 250 : -250)
            result.addPath(row, transform: CGAffineTransform(translationX: -box.midX, y: centre.y - box.midY))
        }
        return result
    }

    private static func serif(italic: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: unit, weight: .light)
        var descriptor = base.fontDescriptor.withDesign(.serif)
        if italic { descriptor = descriptor?.withSymbolicTraits(.traitItalic) }
        return descriptor.map { UIFont(descriptor: $0, size: unit) }
            ?? (italic ? UIFont.italicSystemFont(ofSize: unit) : UIFont.systemFont(ofSize: unit, weight: .light))
    }

    /// Shapes no open font draws as forScore does, sized from its reference stamps (y up, 1000 = box).
    private static func drawnShape(_ name: String) -> CGPath {
        let path = CGMutablePath()
        switch name {
        case "wedge":
            path.addLines(between: [CGPoint(x: -90, y: 111), CGPoint(x: 90, y: 111), CGPoint(x: 0, y: -111)])
            path.closeSubpath()
            return path
        case "thumb":
            let line: CGFloat = 42
            let radius = (347 - line) / 2
            let ring = CGPath(
                ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
            path.addPath(ring.copy(strokingWithWidth: line, lineCap: .butt, lineJoin: .round, miterLimit: 4))
            let half = line / 2
            path.addRect(CGRect(x: -half, y: 10, width: line, height: radius - half - 10))
            path.addRect(CGRect(x: -half, y: radius + half, width: line, height: 458 - 347 / 2 - radius - half))
            return path
        case "bracketBottomLeft", "bracketTopLeft", "bracketBottomRight", "bracketTopRight":
            let line: CGFloat = 42
            let half: CGFloat = 220
            let arm: CGFloat = 230
            let isLeft = name.hasSuffix("Left")
            let isTop = name.hasPrefix("bracketTop")
            let x = isLeft ? -half : half
            let cornerY = isTop ? half : -half
            let corner = CGMutablePath()
            corner.move(to: CGPoint(x: x + (isLeft ? arm : -arm), y: cornerY))
            corner.addLine(to: CGPoint(x: x, y: cornerY))
            corner.addLine(to: CGPoint(x: x, y: -cornerY))
            path.addPath(corner.copy(strokingWithWidth: line, lineCap: .butt, lineJoin: .miter, miterLimit: 4))
            return path
        case "arpeggio":
            let curve = CGMutablePath()
            curve.move(to: CGPoint(x: 0, y: -227))
            curve.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: 70, y: -170), control2: CGPoint(x: 70, y: -57))
            curve.addCurve(to: CGPoint(x: 0, y: 227), control1: CGPoint(x: -70, y: 57), control2: CGPoint(x: -70, y: 170))
            path.addPath(curve.copy(strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 4))
            return path
        default:
            return path
        }
    }
}

enum StampFonts {
    private static let registered: Void = {
        for name in ["Bravura", "Leland"] {
            guard let url = Bundle.module.url(forResource: name, withExtension: "otf", subdirectory: "Fonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    static func font(named name: String, size: CGFloat) -> CTFont {
        _ = registered
        return CTFontCreateWithName(name as CFString, size, nil)
    }
}
