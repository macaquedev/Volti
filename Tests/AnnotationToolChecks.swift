import Foundation

@main
struct AnnotationToolChecks {
    private static func checkFingerWidths() {
        // Timed 700 pt drags over white paper on a 1024 pt, 2x iPad.
        let scale = 1024 / AnnotationSpace.width
        let times = [0.10, 0.16, 0.26, 0.39, 0.62, 1.2, 2.2]
        func check(_ dial: Double, _ variation: VariableWidth, _ pixels: [Double]) {
            precondition(times.count == pixels.count)
            for (duration, expected) in zip(times, pixels) {
                var stroke = FingerStroke(width: BrushSize.width(dial), variation: variation, start: 0)
                stroke.add(.zero, at: 0)
                stroke.add(CGPoint(x: 700 / scale, y: 0), at: duration)
                let actual = stroke.samples[1].diameter * scale * 2
                precondition(abs(actual - expected) < 1.5)
            }
        }
        check(28, .off, Array(repeating: 16, count: times.count))
        check(28, .low, [19.77, 19.86, 18.92, 17.90, 17.18, 16.78, 16.56])
        check(59, .low, [37.9, 36.8, 34.9, 33.9, 33.2, 32.6, 32.3])
        check(3, .low, [3.67, 3.70, 3.71, 3.71, 3.71, 3.48, 3.45])
        for setting in [VariableWidth.medium, .high] {
            check(28, setting, [30.12, 25.65, 21.84, 19.81, 18.36, 17.56, 17.12])
            check(3, setting, [5.75, 5.84, 5.87, 5.87, 5.03, 3.96, 3.78])
        }
        var line = FingerStroke(width: BrushSize.width(28), variation: .high, start: 8)
        precondition(abs(line.width * scale - 8) < 0.001)
        line.add(.zero, at: 7)
        line.add(.zero, at: .infinity)
        line.add(.zero, at: 8)
        line.add(CGPoint(x: 100, y: 0), at: 8.025)
        line.add(CGPoint(x: 101, y: 0), at: 8.025)
        line.add(CGPoint(x: 101, y: 0), at: 8.02)
        line.add(CGPoint(x: 100, y: 0), at: 8.03)
        line.add(CGPoint(x: 101, y: 0), at: 8.04)
        line.finish()
        let samples = line.samples
        precondition(samples.count == 4 && samples[0].diameter == line.width && samples[3].diameter == line.width)
        precondition(samples[1].diameter > 12 && samples[2].diameter < 9)
        precondition(samples[3].point == samples[2].point && samples[3].time > samples[2].time)
        var dot = FingerStroke(width: 2, variation: .low, start: 0)
        dot.add(.zero, at: 0)
        dot.finish()
        precondition(dot.samples.map(\.diameter) == [dot.width, dot.width])
        let dx = dot.samples[1].point.x - dot.samples[0].point.x
        precondition(dx > 0 && dx * scale * 2 < 1 && dot.samples[0].point.x == -dot.samples[1].point.x)
        print("PASS: timed finger ink, speed limits, taps, release and repeated events")
    }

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
        checkFingerWidths()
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

    private static func checkSavedFills() {
        // Local vertices from the iPad after saving and reopening two fills.
        let oval = [(43.85, 0.32), (50.70, 1.25), (56.90, 2.73), (62.30, 4.67),
                    (66.76, 7.05), (70.12, 9.77), (72.25, 12.77), (73, 16),
                    (72.25, 19.21), (70.12, 22.22), (66.76, 24.94), (62.30, 27.31),
                    (56.90, 29.26), (50.70, 30.74), (43.85, 31.67), (36.5, 32),
                    (29.14, 31.67), (22.29, 30.74), (16.09, 29.26), (10.69, 27.31),
                    (6.23, 24.94), (2.86, 22.22), (0.74, 19.21), (0, 16),
                    (0.74, 12.77), (2.86, 9.77), (6.23, 7.05), (10.69, 4.67),
                    (16.09, 2.73), (22.29, 1.25), (29.14, 0.32), (36.5, 0)]
        let rectangle = [(70.49, 32.0), (0.0, 32.0), (0.0, 0.0), (70.49, 0.0)]
        let samples = [(ShapeFill.Kind.ellipse, oval, 73.0), (.rectangle, rectangle, 608.0 * 32 / 276)]
        for (kind, sample, width) in samples {
            let box = CGRect(x: 0, y: 0, width: width, height: 32)
            var points = sample.map { CGPoint(x: $0.0, y: $0.1) }
            precondition(kind.matchesSavedContour(points, in: box))
            points.append(points.removeFirst())
            precondition(kind.matchesSavedContour(points.reversed(), in: box))
            precondition(!kind.matchesSavedContour(points + points, in: box))
            precondition(!kind.matchesSavedContour(Array(points.dropLast()), in: box))
            points.swapAt(1, 2)
            precondition(!kind.matchesSavedContour(points, in: box))
            points.swapAt(1, 2)
            points[1].y += 0.5
            precondition(!kind.matchesSavedContour(points, in: box))
        }
        print("PASS: saved rectangle and oval contours, winding, cuts and disjoint outlines")
    }

    private static func checkFills() {
        checkSavedFills()
        for (shape, kind) in [(AnnotationShape.rectangle, ShapeFill.Kind.rectangle), (.ellipse, .ellipse)] {
            for end in [CGPoint(x: 106, y: 6), CGPoint(x: 200, y: 900),
                        CGPoint(x: 900, y: 300), CGPoint(x: 900, y: 100.25)] {
                let start = CGPoint(x: 200.75, y: 100)
                let fill = ShapeFill(shape: shape, from: start, to: end)!
                let reversed = ShapeFill(shape: shape, from: end, to: start)!
                precondition(fill.kind == kind && fill.bounds == reversed.bounds && fill.centreLine == reversed.centreLine)
                let line = fill.centreLine
                let size = BrushSize.pointSize(forDiameter: ShapeFill.diameter)
                let nib = CGSize(width: size, height: size)
                let rect = ShapeFill.coveredBox(from: line[0], to: line[1], pointSize: nib)!
                precondition(abs(rect.width * fill.scale - fill.bounds.width) < 0.001)
                precondition(abs(rect.height * fill.scale - fill.bounds.height) < 0.001)
                precondition(ShapeFill.coveredBox(from: line[0], to: line[1], pointSize: .zero) == nil)
                precondition(ShapeFill.coveredBox(from: .zero, to: line[1], pointSize: nib) == nil)
            }
        }
        precondition(ShapeFill(shape: .ellipse, from: .zero, to: .zero) == nil)
        precondition(ShapeFill(shape: .rectangle, from: .zero, to: CGPoint(x: 300, y: 0)) == nil)
        precondition(ShapeFill(shape: .line, from: .zero, to: CGPoint(x: 50, y: 40)) == nil)
        print("PASS: solid shape bounds, reversal, local nib coverage and foreign stroke rejection")
    }

    private static func checkShapes() {
        checkFills()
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
        precondition(Shape.allCases.suffix(4).elementsEqual([.ellipse, .staff, .repeatBar, .rectangle]))
        for shape in Shape.allCases {
            precondition(shape.strokes(from: a, to: a).isEmpty)
            precondition(shape.strokes(from: a, to: c, diameter: 0).isEmpty)
            let strokes = shape.glyphStrokes(in: size, lineWidth: 0.5)
            let expected = shape == .staff ? 7 : shape == .repeatBar ? 4 : 1
            precondition(strokes.count == expected)
            for stroke in strokes {
                precondition(stroke.diameter > 0 && stroke.points.count >= 2)
                precondition(stroke.points.allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
            }
            if shape != .staff && shape != .repeatBar {
                let paths = shape.strokes(from: a, to: c, diameter: 2)
                precondition(paths.count == 1 && paths[0].diameter == 2)
                precondition(paths[0].points == shape.outline(from: a, to: c, diameter: 2))
                precondition(strokes[0].points == shape.glyphOutline(in: size))
            }
        }
        checkStaff()
        checkRepeatBar()
        print("Shape widths, arcs, brackets, hairpins, lines, filled arrows, staff, repeat bars and glyphs passed")
    }

    private static func checkStaff() {
        let staff = AnnotationShape.staff
        let scale = 1208 / AnnotationSpace.width
        let a = CGPoint(x: 1032 / scale, y: 508 / scale)
        for height: CGFloat in [148, 32, 500] {
            let b = CGPoint(x: 1760 / scale, y: (508 + height) / scale)
            let strokes = staff.strokes(from: a, to: b)
            precondition(strokes.count == 7)
            for (index, line) in strokes.prefix(5).enumerated() {
                let y = 508 + height * CGFloat(index) / 4
                precondition(line.diameter == AnnotationShape.defaultWidth)
                precondition(line.points.first?.x == a.x && line.points.last?.x == b.x)
                precondition(line.points.allSatisfy { abs($0.y * scale - y) < 0.001 })
            }
            for (line, x) in zip(strokes.suffix(2), [a.x, b.x]) {
                precondition(line.points.allSatisfy { $0.x == x })
                precondition(line.points.first?.y == a.y && line.points.last?.y == b.y)
            }
            let reversed = staff.strokes(from: b, to: a)
            precondition(strokes.map(\.points) == reversed.map(\.points))
        }
        let b = CGPoint(x: a.x + 100, y: a.y + 44)
        for (count, actual) in [(Int.min, 3), (3, 3), (6, 6), (12, 12), (Int.max, 12)] {
            let strokes = staff.strokes(from: a, to: b, diameter: 2, staffLines: count)
            precondition(strokes.count == actual + 2 && strokes.allSatisfy { $0.diameter == 2 })
        }
        for end in [CGPoint(x: a.x - 100, y: a.y), CGPoint(x: a.x, y: a.y + 100)] {
            let flat = staff.strokes(from: a, to: end)
            precondition(flat.count == 1 && flat[0].points.first == a && flat[0].points.last == end)
        }
    }

    private static func checkRepeatBar() {
        let bar = AnnotationShape.repeatBar
        let scale = 1208 / AnnotationSpace.width
        let drags: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (1056, 508, 1300, 752, -1), (1784, 976, 1784, 808, -1),
            (1484, 1148, 1232, 1308, 1), (1076, 1300, 1076, 1160, -1),
            (1788, 1328, 1760, 1092, 1)
        ]
        for (x, y, endX, endY, direction) in drags {
            let a = CGPoint(x: x / scale, y: y / scale), b = CGPoint(x: endX / scale, y: endY / scale)
            let strokes = bar.strokes(from: a, to: b)
            precondition(strokes.count == 4)
            let top = min(y, endY), bottom = max(y, endY)
            let stripes: [(ShapeStroke, CGFloat, CGFloat)] = [(strokes[0], 2.76, 5.52), (strokes[1], 10.35, 1.38)]
            for (stripe, offset, width) in stripes {
                let diameter = stripe.diameter * scale
                precondition(abs(diameter - width) < 0.02)
                precondition(stripe.points.allSatisfy { abs($0.x * scale - endX - direction * offset) < 0.02 })
                precondition(abs(stripe.points.first!.y * scale - diameter / 2 - top) < 0.001)
                precondition(abs(stripe.points.last!.y * scale + diameter / 2 - bottom) < 0.001)
            }
            for (dot, position) in zip(strokes.suffix(2), [CGFloat(0.375), 0.625]) {
                precondition(dot.points.count == 2 && dot.points[0] != dot.points[1])
                precondition(abs(dot.diameter * scale - 4.14) < 0.02)
                for p in dot.points {
                    precondition(abs(p.x * scale - endX - direction * 17.26) < 0.02)
                    precondition(abs(p.y * scale - top - (bottom - top) * position) < 0.001)
                }
            }
            let wide = bar.strokes(from: a, to: b, diameter: 2 * AnnotationShape.defaultWidth)
            precondition(wide.map(\.diameter) == strokes.map { 2 * $0.diameter })
        }
        // Tiled page coordinates in native pixels. Each drag makes one batch
        // with continuous stripes and a pair of dots only inside each staff.
        func checkGroup(_ a: CGPoint, _ b: CGPoint, tops: [CGFloat], dots: [CGFloat]) {
            let spans = tops.map { ($0 / scale)...(($0 + 48) / scale) }
            let strokes = bar.strokes(from: CGPoint(x: a.x / scale, y: a.y / scale),
                                      to: CGPoint(x: b.x / scale, y: b.y / scale), repeatStaves: spans)
            precondition(strokes.count == 2 + dots.count)
            for stripe in strokes.prefix(2) {
                precondition(abs((stripe.points.first!.y - stripe.diameter / 2) * scale - tops.first!) < 0.001)
                precondition(abs((stripe.points.last!.y + stripe.diameter / 2) * scale - tops.last! - 48) < 0.001)
            }
            for (dot, y) in zip(strokes.dropFirst(2), dots) {
                precondition(abs(dot.points[0].x * scale - b.x - (b.x < a.x ? 17.26 : -17.26)) < 0.02)
                precondition(abs(dot.points[0].y * scale - y) < 0.001)
                precondition(abs(dot.diameter * scale - 4.14) < 0.02)
            }
        }
        checkGroup(CGPoint(x: 1036, y: 504), CGPoint(x: 1712, y: 744), tops: [584], dots: [602, 614])
        checkGroup(CGPoint(x: 1336, y: 336), CGPoint(x: 1488, y: 1092),
                   tops: [408, 584, 760, 935], dots: [426, 438, 602, 614, 778, 790, 953, 965])
        checkGroup(CGPoint(x: 1560, y: 1440), CGPoint(x: 1236, y: 1112),
                   tops: [1110, 1286], dots: [1128, 1140, 1304, 1316])
        precondition(bar.strokes(from: .zero, to: CGPoint(x: 1, y: 0)).isEmpty)
        let tiny = bar.strokes(from: .zero, to: CGPoint(x: 0, y: 0.1))
        precondition(tiny.count == 4 && tiny.allSatisfy { $0.diameter > 0 && $0.diameter < 0.1 })
    }
}
