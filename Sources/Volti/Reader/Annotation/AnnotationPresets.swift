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
    static let yellow = RGBA(red: 1, green: 0.93, blue: 0.2, alpha: 0.6)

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

enum StampKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case halfNote, quarterNote, eighthNote, flat, natural, sharp, glasses, breath, fermata, accent, circle, check

    var id: String { rawValue }

    var title: String {
        switch self {
        case .halfNote: "Half Note"
        case .quarterNote: "Quarter Note"
        case .eighthNote: "Eighth Note"
        case .flat: "Flat"
        case .natural: "Natural"
        case .sharp: "Sharp"
        case .glasses: "Watch"
        case .breath: "Breath"
        case .fermata: "Pause"
        case .accent: "Accent"
        case .circle: "Circle"
        case .check: "Check"
        }
    }

    /// Text glyphs draw with the system font; the rest are SF Symbols, apart from the drawn half note.
    var glyph: String? {
        switch self {
        case .quarterNote: "♩"
        case .eighthNote: "♪"
        case .flat: "♭"
        case .natural: "♮"
        case .sharp: "♯"
        case .breath: "’"
        default: nil
        }
    }

    var symbolName: String? {
        switch self {
        case .glasses: "eyeglasses"
        case .fermata: "pause"
        case .accent: "greaterthan"
        case .circle: "circle"
        case .check: "checkmark"
        default: nil
        }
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
    var stamp: StampKind = .halfNote

    static let defaults: [AnnotationPreset] = [
        AnnotationPreset(kind: .stamp, colour: .black, width: 40, stamp: .halfNote),
        AnnotationPreset(kind: .arc, colour: .black, width: 2),
        AnnotationPreset(kind: .pen, colour: .red, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .blue, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .black, width: 1.5),
        AnnotationPreset(kind: .pen, colour: .black, width: 6),
        AnnotationPreset(kind: .pen, colour: .white, width: 14),
        AnnotationPreset(kind: .highlighter, colour: .yellow, width: 22),
    ]
}

enum AnnotationTool: Hashable {
    case preset(UUID)
    case lasso, text, eraser
}

@MainActor
enum PresetLibrary {
    private static let key = "annotation.presets"

    static func load() -> [AnnotationPreset] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let presets = try? JSONDecoder().decode([AnnotationPreset].self, from: data), !presets.isEmpty
        else { return AnnotationPreset.defaults }
        return presets
    }

    static func save(_ presets: [AnnotationPreset]) {
        if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey: key) }
    }
}
