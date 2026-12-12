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
            .scaledBy(x: scale, y: -scale)
            .translatedBy(x: -ink.midX, y: -ink.midY)
        return outline.copy(using: [placement]) ?? outline
    }

    private static func outline(of glyph: MusicGlyph) -> CGPath {
        if let cached = outlines[glyph] { return cached }
        let font = ctFont(glyph.font)
        let path = CGMutablePath()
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
        case .serifItalic: serifItalic as CTFont
        }
    }

    private static var serifItalic: UIFont {
        let base = UIFont.systemFont(ofSize: unit, weight: .light)
        let descriptor = base.fontDescriptor.withDesign(.serif)?.withSymbolicTraits(.traitItalic)
        return descriptor.map { UIFont(descriptor: $0, size: unit) } ?? UIFont.italicSystemFont(ofSize: unit)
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
