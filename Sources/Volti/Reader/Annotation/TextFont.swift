import UIKit

/// forScore's text fonts: a family and one of its named styles.
enum TextFont {
    static let defaultFamily = "Helvetica"
    static let defaultStyle = "Regular"

    static let families = [
        "American Typewriter", "Arial", "Arial Rounded MT Bold", "Baskerville", "Bodoni 72", "Bradley Hand",
        "Chalkboard SE", "Chalkduster", "Cochin", "Copperplate", "Courier", "Didot", "Euphemia UCAS", "Futura",
        "Geeza Pro", "Georgia", "Gill Sans", "Helvetica", "Helvetica Neue", "Hoefler Text", "Marion", "Marker Felt",
        "Noteworthy", "Optima", "Palatino", "Papyrus", "Snell Roundhand", "Thonburi", "Times New Roman",
        "Trebuchet MS", "Verdana", "Zapfino",
    ].filter { !UIFont.fontNames(forFamilyName: $0).isEmpty }

    private static let styleOrder = ["Light", "Light-Italic", "Regular", "Italic", "Bold", "Bold-Italic"]

    /// The styles `family` offers, in forScore's order.
    static func styles(of family: String) -> [String] {
        let offered = styleOrder.filter { font(family: family, style: $0, size: 12, exact: true) != nil }
        return offered.isEmpty ? [defaultStyle] : offered
    }

    static func font(family: String, style: String, size: CGFloat) -> UIFont {
        font(family: family, style: style, size: size, exact: false) ?? .systemFont(ofSize: size)
    }

    private static func font(family: String, style: String, size: CGFloat, exact: Bool) -> UIFont? {
        let names = UIFont.fontNames(forFamilyName: family)
        let words = style.replacingOccurrences(of: "-", with: "").lowercased()
        let wanted = words == "regular" ? [] : (style.contains("Light") ? ["light"] : []) + (style.contains("Bold") ? ["bold"] : [])
            + (style.contains("Italic") ? ["italic", "oblique"] : [])
        let match = names.first { name in
            let suffix = name.split(separator: "-").dropFirst().joined().lowercased()
            if words == "regular" { return suffix.isEmpty || ["regular", "roman", "book", "medium"].contains(suffix) }
            let light = style.contains("Light"), bold = style.contains("Bold"), italic = style.contains("Italic")
            return suffix.contains("light") == light && suffix.contains("bold") == bold
                && (suffix.contains("italic") || suffix.contains("oblique")) == italic && !wanted.isEmpty
                && !["semibold", "heavy", "black", "medium", "thin", "ultralight", "condensed"].contains(where: suffix.contains)
        }
        return match.flatMap { UIFont(name: $0, size: size) }
    }
}

extension AnnotationMark {
    var font: UIFont { TextFont.font(family: fontFamily, style: fontStyle, size: size) }
}
