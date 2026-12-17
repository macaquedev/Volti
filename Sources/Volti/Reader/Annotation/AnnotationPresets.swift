import SwiftUI
import UIKit

struct RGBA: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    static let black = RGBA(red: 0, green: 0, blue: 0)
    static let white = RGBA(red: 1, green: 1, blue: 1)
    static let red = RGBA(red: 0.8, green: 0.2, blue: 0.2)
    static let blue = RGBA(red: 49.0 / 255, green: 0.2, blue: 0.8)
    static let yellow = RGBA(red: 232.0 / 255, green: 250.0 / 255, blue: 34.0 / 255, alpha: 0.5)
    static let previousYellow = RGBA(red: 0.89, green: 0.973, blue: 0, alpha: 0.43)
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

extension RGBA {
    var hsb: HSBA {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return HSBA(hue: h, saturation: s, brightness: b, opacity: alpha)
    }

    init(hsb: HSBA) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: r, green: g, blue: b, alpha: hsb.opacity)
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
    private(set) var stampPercentages: [String: Double] = [:]
    var overlay = false
    var shape = AnnotationShape.arc
    var shapeColours: [String: RGBA] = [:]
    var tintsStamps = true

    static let staffLineRange = 3...12
    var staffLines = 5
    var smartPlacement = true
    var shapeFills: [String: Bool] = [:]

    func isFilled(_ shape: AnnotationShape) -> Bool {
        guard shape == .ellipse || shape == .rectangle else { return false }
        return shapeFills[shape.rawValue] ?? (shape == .rectangle)
    }

    /// Overlay-off ink replaces just the footprint on its own layer.
    /// A fully transparent stroke must never erase earlier work.
    var replacesInk: Bool {
        (kind == .pen || kind == .highlighter) && !overlay && colour.alpha > 0 && colour.alpha < 1
    }

    var fillsShape: Bool { isFilled(shape) }

    func colour(for shape: AnnotationShape) -> RGBA {
        shapeColours[shape.rawValue] ?? (shape == .rectangle ? .white : colour)
    }

    var shapeColour: RGBA { colour(for: shape) }

    var stampSize: Double {
        get { stampPercentages[stamp] ?? BrushSize.clamped(width / 2) }
        set { stampPercentages[stamp] = BrushSize.clamped(newValue) }
    }

    var stampWidth: Double { BrushSize.stampWidth(stampSize) }

    // Black is the original-artwork setting, even while the tint switch is on.
    var stampTint: RGBA? { tintsStamps && colour != .black ? colour : nil }

    mutating func scaleAllStamps(to value: Double) {
        stampPercentages.removeAll()
        width = 2 * BrushSize.clamped(value)
    }

    var brushSize: Double {
        get { BrushSize.value(for: width) }
        set { width = BrushSize.width(newValue) }
    }

    var previewWidth: Double { BrushSize.previewWidth(brushSize) }

    static func newPen() -> Self {
        AnnotationPreset(kind: .pen, colour: RGBA(red: 0.75, green: 0, blue: 0), width: BrushSize.width(3))
    }

    // Each seed needs new identities so an editor in another window can't
    // apply an edit or deletion from before a reset to the restored palette.
    static func defaults() -> [AnnotationPreset] {
        [
            AnnotationPreset(kind: .stamp, colour: .black, width: 40, stamp: StampLibrary.defaultID),
            AnnotationPreset(kind: .arc, colour: .black, width: AnnotationShape.defaultWidth),
            AnnotationPreset(kind: .pen, colour: .red, width: BrushSize.width(3)),
            AnnotationPreset(kind: .pen, colour: .blue, width: BrushSize.width(3)),
            AnnotationPreset(kind: .pen, colour: .black, width: BrushSize.width(3)),
            AnnotationPreset(kind: .pen, colour: .black, width: BrushSize.width(28)),
            AnnotationPreset(kind: .pen, colour: .white, width: BrushSize.width(28)),
            AnnotationPreset(kind: .highlighter, colour: .yellow, width: BrushSize.width(59), overlay: true),
        ]
    }
}

extension AnnotationPreset {
    private enum CodingKeys: String, CodingKey {
        case id, kind, colour, width, stamp, stampPercentages, overlay, shape, shapeColours, tintsStamps
        case staffLines, smartPlacement, shapeFills
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .kind)
        colour = try values.decode(RGBA.self, forKey: .colour)
        width = try values.decode(Double.self, forKey: .width)
        stamp = try values.decodeIfPresent(String.self, forKey: .stamp) ?? StampLibrary.defaultID
        stampPercentages = try values.decodeIfPresent([String: Double].self, forKey: .stampPercentages) ?? [:]
        overlay = try values.decodeIfPresent(Bool.self, forKey: .overlay) ?? (kind == .highlighter)
        shape = try values.decodeIfPresent(AnnotationShape.self, forKey: .shape) ?? .arc
        shapeColours = try values.decodeIfPresent([String: RGBA].self, forKey: .shapeColours) ?? [:]
        tintsStamps = try values.decodeIfPresent(Bool.self, forKey: .tintsStamps) ?? true
        if let lines = try? values.decode(Int.self, forKey: .staffLines) {
            staffLines = min(Self.staffLineRange.upperBound, max(Self.staffLineRange.lowerBound, lines))
        }
        smartPlacement = (try? values.decode(Bool.self, forKey: .smartPlacement)) ?? true
        if let fills = try? values.decode([String: Bool].self, forKey: .shapeFills) {
            shapeFills = fills
        } else if kind == .arc {
            // Older rectangles were strokes inheriting the pen colour. Keep a
            // selected or individually coloured one unchanged across upgrades.
            let key = AnnotationShape.rectangle.rawValue
            if shape == .rectangle || shapeColours[key] != nil {
                shapeFills[key] = false
                shapeColours[key] = shapeColours[key] ?? colour
            }
        }
    }
}

@MainActor
enum PresetLibrary {
    private static let key = SettingsReset.drawingPresetsKey
    private static let stampDefaultKey = "annotation.presets.halfNoteStampDefault"
    private static let shapeKey = "annotation.presets.shapeScale"
    private static let brushKey = "annotation.presets.brushScale"
    private static let highlighterKey = "annotation.presets.highlighterCoverage"

    // A continuous slider changes at frame rate. Compare the encoded data
    // with defaults to avoid decoding the palette on every movement.
    private static var cache: (data: Data, presets: [AnnotationPreset])?

    static func isCurrent(_ preset: AnnotationPreset) -> Bool {
        load().contains(preset)
    }

    static func edit(_ change: (inout [AnnotationPreset]) -> Void) -> [AnnotationPreset] {
        let original = load()
        var updated = original
        change(&updated)
        if updated != original { save(updated) }
        return updated
    }

    static func load() -> [AnnotationPreset] {
        let stored = UserDefaults.standard.data(forKey: key)
        if let cache, stored == cache.data { return cache.presets }
        guard let data = stored,
              let presets = try? JSONDecoder().decode([AnnotationPreset].self, from: data), !presets.isEmpty
        else {
            let presets = AnnotationPreset.defaults()
            save(presets)
            UserDefaults.standard.set(true, forKey: shapeKey)
            UserDefaults.standard.set(true, forKey: brushKey)
            UserDefaults.standard.set(true, forKey: highlighterKey)
            UserDefaults.standard.set(true, forKey: stampDefaultKey)
            return presets
        }
        cache = (data, presets)
        var updated = migratingBrushes(migratingOldStampDefault(presets))
        if !UserDefaults.standard.bool(forKey: highlighterKey) {
            // Limit this one-time change to the factory highlighter in its
            // original slot. Existing strokes carry their own ink colour.
            let defaults = AnnotationPreset.defaults()
            if updated.map(\.kind) == defaults.map(\.kind),
               let index = defaults.firstIndex(where: { $0.kind == .highlighter }),
               updated[index].colour == .previousYellow,
               updated[index].width == defaults[index].width, updated[index].overlay {
                updated[index].colour = defaults[index].colour
                save(updated)
            }
            UserDefaults.standard.set(true, forKey: highlighterKey)
        }
        // Width 2 was the original shape default and is also a valid new
        // slider choice. Upgrade it only once, retaining colours and IDs.
        if !UserDefaults.standard.bool(forKey: shapeKey) {
            for index in updated.indices where updated[index].kind == .arc && updated[index].width == 2 {
                updated[index].width = AnnotationShape.defaultWidth
            }
            save(updated)
            UserDefaults.standard.set(true, forKey: shapeKey)
        }
        return updated
    }

    /// Upgrade only the original palette. A reordered, extended or customised
    /// palette is the reader's own. Retain the IDs used by remembered tools.
    private static func migratingBrushes(_ presets: [AnnotationPreset]) -> [AnnotationPreset] {
        guard !UserDefaults.standard.bool(forKey: brushKey) else { return presets }
        UserDefaults.standard.set(true, forKey: brushKey)
        let original: [(RGBA, Double)] = [
            (RGBA(red: 0.86, green: 0.1, blue: 0.1), 1.5), (RGBA(red: 0.1, green: 0.2, blue: 0.85), 1.5),
            (.black, 1.5), (.black, 6), (.white, 14), (.previousYellow, 16),
        ]
        let defaults = AnnotationPreset.defaults()
        guard presets.map(\.kind) == defaults.map(\.kind) else { return presets }
        let start = defaults.count - original.count
        for (index, pair) in original.enumerated() {
            let preset = presets[index + start]
            guard preset.colour == pair.0 || (preset.kind == .highlighter && preset.colour == .legacyYellow),
                  preset.width == pair.1,
                  preset.overlay == defaults[index + start].overlay else { return presets }
        }
        var presets = presets
        for index in start..<defaults.count {
            presets[index].colour = defaults[index].colour
            presets[index].width = defaults[index].width
        }
        save(presets)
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

    private static func save(_ presets: [AnnotationPreset]) {
        guard let data = try? JSONEncoder().encode(presets) else { return }
        cache = (data, presets)
        UserDefaults.standard.set(data, forKey: key)
    }
}
