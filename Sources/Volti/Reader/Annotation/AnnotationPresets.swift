import SwiftUI
import UIKit

struct RGBA: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let black = RGBA(red: 0, green: 0, blue: 0)
    static let white = RGBA(red: 1, green: 1, blue: 1)
    static let red = RGBA(red: 0.86, green: 0.1, blue: 0.1)
    static let blue = RGBA(red: 0.1, green: 0.2, blue: 0.85)
    static let yellow = RGBA(red: 0.89, green: 0.973, blue: 0, alpha: 0.43)
    static let legacyYellow = RGBA(red: 1, green: 0.93, blue: 0.2, alpha: 0.6)

    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
    var color: Color { Color(uiColor) }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ colour: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: r, green: g, blue: b, alpha: a)
    }

    var hex: String {
        String(format: "#%02X%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255), Int(alpha * 255))
    }

    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(digits, radix: 16) ?? 0xFF
        let hasAlpha = digits.count == 8
        let shift: UInt64 = hasAlpha ? 8 : 0
        self.init(
            red: Double((value >> (16 + shift)) & 0xFF) / 255,
            green: Double((value >> (8 + shift)) & 0xFF) / 255,
            blue: Double((value >> shift) & 0xFF) / 255,
            alpha: hasAlpha ? Double(value & 0xFF) / 255 : 1)
    }
}

struct HSBA: Hashable, Sendable {
    var hue: Double
    var saturation: Double
    var brightness: Double
}

extension RGBA {
    var hsb: HSBA {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return HSBA(hue: h, saturation: s, brightness: b)
    }

    init(hsb: HSBA) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: r, green: g, blue: b)
    }
}

struct AnnotationPreset: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case pen, highlighter, arc, stamp

        var id: String { rawValue }
        var title: String {
            switch self {
            case .pen: "Pen"
            case .highlighter: "Highlighter"
            case .arc: "Arc"
            case .stamp: "Stamp"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var colour: RGBA
    var width: Double
    var stamp = StampLibrary.defaultID
    var overlay = false
    var shape = AnnotationShape.arc
    var shapeColours: [String: RGBA] = [:]
    var tintsStamps = true

    func colour(for shape: AnnotationShape) -> RGBA { shapeColours[shape.rawValue] ?? colour }
    var shapeColour: RGBA { colour(for: shape) }

    static let defaults: [AnnotationPreset] = [
        AnnotationPreset(kind: .stamp, colour: .black, width: 40, stamp: StampLibrary.defaultID),
        AnnotationPreset(kind: .arc, colour: .black, width: 2),
        AnnotationPreset(kind: .pen, colour: .red, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .blue, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .black, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .black, width: 6),
        AnnotationPreset(kind: .pen, colour: .white, width: 14),
        AnnotationPreset(kind: .highlighter, colour: .yellow, width: 16, overlay: true),
    ]
}

extension AnnotationPreset {
    private enum CodingKeys: String, CodingKey { case id, kind, colour, width, stamp, overlay, shape, shapeColours, tintsStamps }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .kind)
        colour = try values.decode(RGBA.self, forKey: .colour)
        width = try values.decode(Double.self, forKey: .width)
        stamp = try values.decodeIfPresent(String.self, forKey: .stamp) ?? StampLibrary.defaultID
        overlay = try values.decodeIfPresent(Bool.self, forKey: .overlay) ?? (kind == .highlighter)
        shape = try values.decodeIfPresent(AnnotationShape.self, forKey: .shape) ?? .arc
        shapeColours = try values.decodeIfPresent([String: RGBA].self, forKey: .shapeColours) ?? [:]
        tintsStamps = try values.decodeIfPresent(Bool.self, forKey: .tintsStamps) ?? true
    }
}

enum AnnotationTool: Hashable {
    case preset(UUID)
    case lasso, text, eraser
}

@MainActor
enum PresetLibrary {
    private static let key = "annotation.presets"
    private static let stampDefaultKey = "annotation.presets.halfNoteStampDefault"
    private static let highlighterKey = "annotation.presets.forScoreHighlighterMonoline"

    static func load() -> [AnnotationPreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let presets = try? JSONDecoder().decode([AnnotationPreset].self, from: data), !presets.isEmpty
        else { return AnnotationPreset.defaults }
        return migratingOldHighlighter(migratingOldStampDefault(presets))
    }

    /// The first release drew the highlighter as a faint PencilKit marker with flat caps.
    private static func migratingOldHighlighter(_ presets: [AnnotationPreset]) -> [AnnotationPreset] {
        guard !UserDefaults.standard.bool(forKey: highlighterKey) else { return presets }
        UserDefaults.standard.set(true, forKey: highlighterKey)
        var presets = presets
        var changed = false
        for index in presets.indices where presets[index].kind == .highlighter && [.legacyYellow, .yellow].contains(presets[index].colour) {
            presets[index].colour = .yellow
            presets[index].width = 16
            changed = true
        }
        if changed { save(presets) }
        return presets
    }

    /// The first release defaulted the stamp tool to a sharp; forScore's is a half note.
    private static func migratingOldStampDefault(_ presets: [AnnotationPreset]) -> [AnnotationPreset] {
        guard !UserDefaults.standard.bool(forKey: stampDefaultKey) else { return presets }
        UserDefaults.standard.set(true, forKey: stampDefaultKey)
        var presets = presets
        guard let index = presets.firstIndex(where: { $0.kind == .stamp && ["sharp", "music.sharp"].contains($0.stamp) })
        else { return presets }
        presets[index].stamp = StampLibrary.defaultID
        save(presets)
        return presets
    }

    static func save(_ presets: [AnnotationPreset]) {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: key) }
    }
}
