import CoreGraphics
import Foundation

enum StampFont: Hashable, Sendable {
    case bravura, leland, sans, serif, serifItalic, serifBold
    /// Stacked time-signature digits, named by `text` as "6/8".
    case timeSignature
    /// An upright serif numeral followed by italic letters, as in "8va".
    case ottava
    /// A shape drawn in code, named by `text`, in em units where 1000 is the stamp box.
    case drawn
}

/// `scale` is the font size as a fraction of the stamp box, `offset` the ink centre's distance from
/// the box centre in box units, and `dot` the augmentation dot's origin in em units from the end of `text`.
struct MusicGlyph: Hashable, Sendable {
    var font: StampFont
    var text: String
    var scale: CGFloat
    var offset: CGPoint
    var dot: CGPoint?
    var horizontalScale: CGFloat = 1
}

struct Stamp: Identifiable, Hashable, Sendable {
    enum Artwork: Hashable, Sendable {
        case music(MusicGlyph)
        case symbol(String)
        case image(URL)
    }

    let id: String
    let title: String
    let artwork: Artwork

    static func music(
        _ name: String, _ title: String, _ font: StampFont, _ text: String,
        scale: CGFloat, offset: CGPoint, dot: CGPoint? = nil, horizontalScale: CGFloat = 1
    ) -> Stamp {
        Stamp(id: "music.\(name)", title: title, artwork: .music(MusicGlyph(
            font: font, text: text, scale: scale, offset: offset, dot: dot, horizontalScale: horizontalScale)))
    }

    static func symbol(_ name: String) -> Stamp {
        Stamp(id: "sf.\(name)", title: name.replacingOccurrences(of: ".", with: " "), artwork: .symbol(name))
    }
}

struct StampSet: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let stamps: [Stamp]
}
