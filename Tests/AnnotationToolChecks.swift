import Foundation

@main
struct AnnotationToolChecks {
    private static func checkStampScale() {
        // Half-note ink heights on the 2048 pixel reference sheet.
        for (dial, measured) in [(1.0, 37.0), (10, 53), (20, 67), (40, 94), (50, 108), (80, 153), (100, 180)] {
            let box = BrushSize.stampWidth(dial) * 2048 / AnnotationSpace.width
            precondition(abs(box * 0.9232 - measured) < 2.5)
        }
        precondition(BrushSize.stampWidth(-1) == 20 && BrushSize.stampWidth(101) == 95)
        precondition(BrushSize.stampWidth(20) == 35)
    }

    private static func checkSelectionAdjustments() {
        let blank = SelectionPalette()
        let halfway = HSBA(hue: 0.5, saturation: 0.5, brightness: 0.5, opacity: 0.5)
        precondition(blank.initial == halfway && blank.adjustment(for: halfway) == nil)
        let red = HSBA(hue: 0, saturation: 0.75, brightness: 0.8)
        let blue = HSBA(hue: 0.665, saturation: 0.76, brightness: 0.8)
        var single = SelectionPalette()
        single.add(red, area: 112)
        precondition(single.initial == red && single.adjustment(for: red) == red)
        var changed = red
        changed.opacity = HSBA.dragged(from: red.opacity, by: -66, width: 272)
        precondition(single.adjustment(for: changed)?.opacity == 0.75)
        precondition(HSBA.dragged(from: 0.72, by: 0, width: 272) == 0.72)
        precondition(HSBA.dragged(from: 0, by: 263, width: 272) == 263.0 / 264)
        precondition(HSBA.dragged(from: 0, by: 264, width: 272) == 1)
        precondition(HSBA.dragged(from: 0.25, by: 132, width: 272) == 0.75)
        precondition(HSBA.dragged(from: 0.25, by: -132, width: 272) == 0)
        precondition(HSBA.dragged(from: 0.625, by: 132, width: 272) == 1)
        precondition(HSBA.dragged(from: 0.5, by: 16, width: 8) == 0.5)
        precondition(HSBA.dragged(from: 0.5, by: .nan, width: 272) == 0.5)
        for (value, expected) in [(0.0, 0.0), (0.01, 0), (0.5, 134.5), (0.75, 203.25),
                                  (0.8, 217), (1, 272), (1.1, 272)] {
            precondition(HSBA.fillWidth(for: value, width: 272) == expected)
        }
        let yellow = HSBA(hue: 0.18056, saturation: 0.864, brightness: 250.0 / 255, opacity: 0.5)
        var highlight = SelectionPalette()
        highlight.add(yellow, area: 200)
        let sample = highlight.initial
        precondition(sample.opacity == 1 && sample.brightness == 125.0 / 255)
        precondition(highlight.adjustment(for: sample)?.applied(toOpacity: yellow.opacity).opacity == 0.5)
        var dimmed = sample
        dimmed.opacity = 0.5
        precondition(dimmed.applied(toOpacity: yellow.opacity).opacity == 0.25)
        precondition(dimmed.applied(toOpacity: 1).opacity == 0.5)
        precondition(dimmed.applied(toOpacity: 0).opacity == 0)
        precondition(dimmed.applied(toOpacity: 0.5).selectionSample.brightness == 125.0 / 1020)
        for colours in [[blue, red], [red, blue]] {
            var mixed = SelectionPalette()
            for colour in colours { mixed.add(colour, area: 120) }
            precondition(mixed.initial == blue && mixed.adjustment(for: mixed.initial) == blue)
            mixed.add(red, area: 90)
            precondition(mixed.initial == red && mixed.adjustment(for: changed) == changed)
        }
        var raster = SelectionPalette()
        raster.includePixels(red)
        precondition(raster.adjustment(for: red) == nil && raster.adjustment(for: blue) == blue)
        print("Lasso uses absolute colour, relative drags and a stable dominant ink")
    }

    private static func checkDrawingReset(_ defaults: UserDefaults) {
        let oldPen = UUID(), newPen = UUID()
        defaults.set(Data([1, 2, 3]), forKey: "annotation.presets")
        defaults.set(oldPen.uuidString, forKey: "setting.defaultAnnotationTool")
        AnnotationTool.preset(oldPen).remember(in: defaults)
        let protected = ["annotation.presets.brushScale", "annotation.eraserWidth", "annotation.barAtBottom",
                         "setting.pencilAutoEnter", "setting.variableWidth", "setting.pencilTilt", "setting.pencilPressure",
                         "settings.profiles", "settings.activeProfile", "restriction.deleting", "shortcuts.bindings"]
        for key in protected { defaults.set(key, forKey: key) }
        for _ in 0..<2 {
            SettingsReset.drawingPresets(in: defaults)
            precondition(defaults.object(forKey: "annotation.presets") == nil)
            precondition(protected.allSatisfy { defaults.string(forKey: $0) == $0 })
            precondition(defaults.string(forKey: "setting.defaultAnnotationTool") == oldPen.uuidString)
            precondition(defaults.data(forKey: "annotation.lastTool") != nil)
            precondition(AnnotationTool.onEntry(presets: [(newPen, "pen")], defaults: defaults) == .preset(newPen))
        }
        print("Drawing reset preserves independent preferences and falls back from stale preset IDs")
    }

    static func main() {
        RulerGeometryChecks.run()
        checkStampScale()
        checkSelectionAdjustments()
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        checkDrawingReset(defaults)
        defaults.removePersistentDomain(forName: suite)
        let pen = UUID(), stamp = UUID()
        let presets = [(pen, "pen"), (stamp, "stamp")]
        func entry() -> AnnotationTool { .onEntry(presets: presets, defaults: defaults) }
        precondition(entry() == .preset(pen))
        AnnotationTool.preset(stamp).remember(in: defaults)
        precondition(entry() == .preset(stamp))
        defaults.set(false, forKey: "setting.rememberTool")
        defaults.set("text", forKey: "setting.defaultAnnotationTool")
        AnnotationTool.eraser.remember(in: defaults)
        precondition(entry() == .text)
        defaults.set(true, forKey: "setting.rememberTool")
        precondition(entry() == .preset(stamp))
        AnnotationTool.preset(UUID()).remember(in: defaults)
        precondition(entry() == .text)
        defaults.set("unknown", forKey: "setting.defaultAnnotationTool")
        precondition(entry() == .preset(pen))
        print("Remembered, default, removed and unknown annotation tool checks passed")
        defaults.removePersistentDomain(forName: suite)
        let duplicate = UUID(), highlighter = UUID(), arc = UUID()
        let tools = presets + [(duplicate, "pen"), (highlighter, "highlighter"), (arc, "arc")]
        func selected() -> AnnotationTool { .onEntry(presets: tools, defaults: defaults) }
        var options = AnnotationToolSettings(presets: tools, defaults: defaults)
        precondition(options.defaultID == nil && options.ignored.isEmpty)
        let families: [AnnotationToolSettings.Family: AnnotationTool] = [
            .stamps: .preset(stamp), .shapes: .preset(arc), .lasso: .lasso, .text: .text, .erase: .eraser,
        ]
        precondition(families.count == AnnotationToolSettings.Family.allCases.count)
        for family in families.keys {
            options.ignored = [family]
            options.save(in: defaults)
            for (other, tool) in families {
                tool.remember(in: defaults)
                precondition(selected() == (family == other ? .preset(pen) : tool))
            }
        }
        options.ignored = Set(families.keys)
        options.save(in: defaults)
        AnnotationTool.preset(highlighter).remember(in: defaults)
        precondition(selected() == .preset(highlighter))
        for id in [duplicate, arc, stamp, highlighter] {
            options.defaultID = id
            options.save(in: defaults)
            AnnotationTool.text.remember(in: defaults)
            precondition(AnnotationTool.onEntry(presets: tools.reversed(), defaults: defaults) == .preset(id))
            let removed = tools.filter { $0.0 != id }
            precondition(AnnotationTool.onEntry(presets: removed, defaults: defaults) == .preset(pen))
            precondition(AnnotationToolSettings(presets: removed, defaults: defaults).defaultID == nil)
        }
        options.defaultID = nil
        options.save(in: defaults)
        precondition(AnnotationToolSettings(presets: tools, defaults: defaults).ignored == Set(families.keys))
        precondition(selected() == .preset(pen))
        AnnotationTool.preset(duplicate).remember(in: defaults)
        precondition(selected() == .preset(duplicate))
        defaults.set(false, forKey: "setting.rememberTool")
        defaults.set("stamp", forKey: "setting.defaultAnnotationTool")
        options = AnnotationToolSettings(presets: tools, defaults: defaults)
        precondition(options.defaultID == stamp)
        options.save(in: defaults)
        precondition(defaults.object(forKey: "setting.rememberTool") == nil)
        precondition(selected() == .preset(stamp))
        print("Independent remembered families and per-preset defaults passed")

        func shortcut(_ range: NSRange, _ replacement: String = ". ") -> String? {
            AnnotationToolSettings.overridingPeriod(in: "🎵 cue ", range: range, replacement: replacement, defaults: defaults)
        }
        let range = NSRange(location: 6, length: 1)
        precondition(shortcut(range) == "🎵 cue  ")
        precondition(shortcut(range, " ") == nil)
        precondition(shortcut(NSRange(location: 5, length: 1)) == nil)
        precondition(shortcut(NSRange(location: 6, length: 0)) == nil)
        defaults.set(true, forKey: AnnotationToolSettings.doubleSpaceKey)
        precondition(shortcut(range) == nil)
        print("Annotation text period preference and UTF-16 replacement checks passed")
        // Widths from a 2x iPad screenshot, including antialiased edge coverage.
        for (setting, pixels) in [(0.0, 1.84), (3, 3.38), (28, 16.40), (59, 32.24), (100, 53.94)] {
            precondition(abs(BrushSize.width(setting) * 2 - pixels) < 0.35)
        }
        for i in 0...100 {
            let diameter = BrushSize.width(Double(i))
            precondition(BrushSize.value(for: diameter) == Double(i))
            let encoded = BrushSize.pointSize(forDiameter: diameter)
            precondition(abs(BrushSize.diameter(forPointSize: encoded) - diameter) < 0.00001)
        }
        precondition(BrushSize.width(-1) == BrushSize.width(0) && BrushSize.value(for: .nan) == 0)
        precondition(BrushSize.width(200) == BrushSize.width(100))
        print("Brush widths, endpoints and all 101 dial positions passed")
        checkBrushPreview()
        checkShapes()
    }

    private static func checkBrushPreview() {
        // Measured from the Brush Style samples at 2x, in pixels.
        for (setting, peak, stroke) in [(0.0, 29.5, 2.0), (3, 29, 3), (59, 24, 24), (100, 20, 40)] {
            let sample = BrushSize.Preview(value: setting, in: CGSize(width: 206, height: 60))
            precondition(sample.centre == CGPoint(x: 103, y: 30))
            precondition(sample.start == CGPoint(x: 33, y: 30) && sample.end == CGPoint(x: 173, y: 30))
            precondition(abs(sample.lineWidth * 2 - stroke) < 0.5)
            for (control, x) in [(sample.firstControl, 68.0), (sample.secondControl, 138.0)] {
                precondition(control.x == x)
                let midpoint = (control.y + sample.centre.y) / 2
                let delta = control.x < sample.centre.x ? -peak : peak
                precondition(abs((midpoint - sample.centre.y) * 2 - delta) < 0.5)
            }
        }
        print("Brush Style preview endpoints, extrema and stroke widths passed")
    }

    private static func checkShapes() {
        typealias Shape = AnnotationShape
        let pixelsPerUnit = 2048 / AnnotationSpace.width
        for (setting, pixels) in [(0.0, 0.45), (22, 2.67), (100, 10.67)] {
            precondition(abs(Shape.width(setting) * pixelsPerUnit - pixels) < 0.05)
        }
        precondition(Shape.defaultWidth == Shape.width(22))
        for setting in 0...100 {
            let width = Shape.width(Double(setting))
            precondition(Shape.value(forWidth: width) == Double(setting))
        }

        let a = CGPoint(x: 0, y: 40), b = CGPoint(x: 500, y: 40)
        let above = Shape.arc.outline(from: a, to: b)
        let below = Shape.parenthesis.outline(from: a, to: b)
        precondition(above.first == a && above.last == b)
        precondition(abs((a.y - above[above.count / 2].y) * pixelsPerUnit - 47.5) < 0.1)
        for (top, bottom) in zip(above, below) {
            precondition(top.x == bottom.x && abs(top.y + bottom.y - 2 * a.y) < 0.001)
        }
        let c = CGPoint(x: 100, y: 55)
        for (shape, height) in [(Shape.bracketRight, -13.0), (.bracketLeft, 13.0)] {
            let bracket = shape.outline(from: a, to: c)
            for point in [a, c] {
                precondition(bracket.contains(CGPoint(x: point.x, y: point.y - height / 2)))
                precondition(bracket.contains(CGPoint(x: point.x, y: point.y + height / 2)))
            }
        }
        let crescendo = Shape.angleUp.outline(from: a, to: c)
        precondition(crescendo.contains(a) && crescendo.contains(c) && crescendo.contains(CGPoint(x: 100, y: 25)))
        let diminuendo = Shape.angleDown.outline(from: c, to: a)
        precondition(diminuendo.contains(a) && diminuendo.contains(c) && diminuendo.contains(CGPoint(x: 0, y: 70)))
        for shape in [Shape.angleUp, .angleDown] {
            precondition(shape.outline(from: a, to: c) == shape.outline(from: c, to: a))
            precondition(shape.outline(from: b, to: a).allSatisfy { $0.y == a.y })
        }

        let line = Shape.line.outline(from: c, to: a)
        precondition(line.first == c && line.last == a)
        // The cap ends on the target. Adjacent sweeps cover the arrowhead
        // without gaps even at the minimum dial setting.
        for setting in [0.0, 22, 100] {
            let width = Shape.width(setting)
            let arrow = Shape.arrow.outline(from: a, to: b, diameter: width)
            precondition(arrow.first == a && abs(arrow.last!.x + width / 2 - b.x) < 0.001)
            precondition(abs(arrow.map { $0.y }.max()! - b.y + width / 2 - 6) < 0.001)
            let head = arrow.filter { $0.x > b.x - 10 }
            for (p, q) in zip(head, head.dropFirst()) { precondition(abs(q.x - p.x) <= width) }
        }
        let size = CGSize(width: 30, height: 24)
        for shape in Shape.allCases.prefix(8) {
            let glyph = shape.glyphOutline(in: size)
            precondition(!glyph.isEmpty && glyph.allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
        }
        print("Shape widths, arcs, brackets, hairpins, lines, filled arrows and glyphs passed")
    }
}
