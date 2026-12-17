import Foundation

@main @MainActor
struct PresetMigrationChecks {
    private static let suite = UUID().uuidString
    static let defaults = UserDefaults(suiteName: suite)!
    private static let key = SettingsReset.drawingPresetsKey

    private static func checkOverlay() {
        for kind in AnnotationPreset.Kind.allCases {
            var brush = AnnotationPreset(kind: kind, colour: .yellow, width: 16, overlay: true)
            precondition(!brush.replacesInk)
            brush.overlay = false
            precondition(brush.replacesInk == (kind == .pen || kind == .highlighter))
            for opacity in [0.0, 1.0] {
                brush.colour.alpha = opacity
                precondition(!brush.replacesInk)
            }
        }
        print("PASS: only translucent pens with Overlay off replace ink")
    }

    static func main() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        try checkShapeSettings()
        try checkStampTint()
        checkOverlay()
        var legacy = AnnotationPreset.defaults()
        let brushes: [(RGBA, Double)] = [
            (RGBA(red: 0.86, green: 0.1, blue: 0.1), 1.5),
            (RGBA(red: 0.1, green: 0.2, blue: 0.85), 1.5),
            (.black, 1.5), (.black, 6), (.white, 14), (.previousYellow, 16),
        ]
        for (index, brush) in brushes.enumerated() {
            legacy[index + 2].colour = brush.0
            legacy[index + 2].width = brush.1
        }

        // A stock palette upgrades in place and retains the remembered tool.
        var stock = legacy
        stock[0].stamp = "sharp"
        stock[1].width = 2
        defaults.set(try JSONEncoder().encode(stock), forKey: key)
        AnnotationTool.preset(stock[3].id).remember(in: defaults)
        let upgraded = PresetLibrary.load()
        var expected = AnnotationPreset.defaults()
        for i in expected.indices { expected[i].id = stock[i].id }
        precondition(upgraded == expected)
        let stored = defaults.data(forKey: key)!
        let decoded = try JSONDecoder().decode([AnnotationPreset].self, from: stored)
        precondition(decoded == expected)
        precondition(PresetLibrary.load() == expected && defaults.data(forKey: key) == stored)
        precondition(entry(upgraded) == .preset(stock[3].id))

        // Another window can now deliberately choose width 2 or reset the tools.
        expected[1].width = 2
        defaults.set(try JSONEncoder().encode(expected), forKey: key)
        precondition(PresetLibrary.load() == expected)
        let pending = upgraded[0]
        precondition(PresetLibrary.isCurrent(pending), "An edit to another tool blocked the stamp")
        expected[0].stampSize = 73
        defaults.set(try JSONEncoder().encode(expected), forKey: key)
        precondition(!PresetLibrary.isCurrent(pending), "A stale stamp was allowed to publish new artwork")
        precondition(PresetLibrary.isCurrent(expected[0]))
        SettingsReset.drawingPresets(in: defaults)
        let reset = PresetLibrary.load()
        precondition(!PresetLibrary.isCurrent(expected[0]))
        precondition(Set(reset.map(\.id)).isDisjoint(with: stock.map(\.id)))
        precondition(PresetLibrary.load() == reset && entry(reset) == .preset(reset[2].id))
        print("PASS: stock brush migration, external changes, reset and remembered tools")

        // The old brush suffix alone cannot establish factory order.
        defaults.removePersistentDomain(forName: suite)
        legacy.swapAt(0, 1)
        let reordered = try JSONEncoder().encode(legacy)
        defaults.set(reordered, forKey: key)
        precondition(PresetLibrary.load() == legacy, "Brush migration overwrote a reordered stamp and arc palette")
        let persisted = try JSONDecoder().decode([AnnotationPreset].self, from: defaults.data(forKey: key)!)
        precondition(persisted == legacy && PresetLibrary.load() == legacy)
        print("PASS: swapping the stamp and arc preserves every legacy brush and preset ID")
    }

    private static func checkStampTint() throws {
        var preset = AnnotationPreset.defaults()[0]
        preset.stamp = "img.test"
        precondition(preset.tintsStamps && preset.stampTint == nil, "Black should preserve imported colours")
        preset.colour = .red
        let placed = preset.stampTint
        preset.tintsStamps = false
        precondition(placed == .red && preset.colour == .red && preset.stampTint == nil)
        var saved = try JSONDecoder().decode(AnnotationPreset.self, from: JSONEncoder().encode(preset))
        saved.tintsStamps = true
        precondition(saved.stampTint == .red)
        saved.colour = RGBA(red: 0.2, green: 0.2, blue: 0.2)
        precondition(saved.stampTint == saved.colour)
        saved.colour = .black
        precondition(saved.stampTint == nil)
        print("PASS: stamp tint preserves artwork in black, remembers colour and applies gray")
    }

    private static func checkShapeSettings() throws {
        let factory = AnnotationPreset.defaults().first { $0.kind == .arc }!
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        func legacy(_ original: AnnotationPreset, lines: Int? = nil) throws -> AnnotationPreset {
            var object = try JSONSerialization.jsonObject(with: encoder.encode(original)) as! [String: Any]
            object.removeValue(forKey: "shapeFills")
            object.removeValue(forKey: "smartPlacement")
            object["staffLines"] = lines
            return try decoder.decode(AnnotationPreset.self, from: JSONSerialization.data(withJSONObject: object))
        }
        let restored = try legacy(factory)
        precondition(restored == factory && restored.staffLines == 5 && restored.smartPlacement)
        precondition(restored.isFilled(.rectangle) && restored.colour(for: .rectangle) == .white)
        precondition(!restored.isFilled(.ellipse) && restored.colour(for: .ellipse) == .black)
        var custom = factory
        custom.shape = .rectangle
        let selected = try legacy(custom, lines: 25)
        precondition(!selected.fillsShape && selected.shapeColour == .black && selected.staffLines == 12)
        custom.shape = .arc
        custom.shapeColours[AnnotationShape.rectangle.rawValue] = .red
        var edited = try legacy(custom, lines: -3)
        precondition(!edited.isFilled(.rectangle) && edited.colour(for: .rectangle) == .red && edited.staffLines == 3)
        edited.shape = .ellipse
        edited.shapeFills[AnnotationShape.ellipse.rawValue] = true
        edited.shapeColours[AnnotationShape.ellipse.rawValue] = .blue
        edited.smartPlacement = false
        edited.staffLines = 8
        let roundTrip = try decoder.decode(AnnotationPreset.self, from: encoder.encode(edited))
        precondition(roundTrip == edited && roundTrip.id == factory.id)
        precondition(roundTrip.fillsShape && !roundTrip.isFilled(.rectangle) && roundTrip.shapeColour == .blue)
        print("PASS: shape settings defaults, legacy rectangle strokes, independent fills and colours")
    }

    private static func entry(_ presets: [AnnotationPreset]) -> AnnotationTool {
        AnnotationTool.onEntry(presets: presets.map { ($0.id, $0.kind.rawValue) }, defaults: defaults)
    }
}
