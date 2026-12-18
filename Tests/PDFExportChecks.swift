import Foundation

/// Use the production incremental writer with hand-authored appearances
/// because the app's PencilKit renderer is unavailable on Linux.
#if !PDF_HOST_BATCH
@main
#endif
struct PDFExportChecks {
    static func ink(page: Int, y: Int, rgb: [Double]) -> PDFAnnotationDraft {
        let points = [100, 200, 300].map { CGPoint(x: $0, y: y) }
        let path = rgb.map { String($0) }.joined(separator: " ")
            + " RG 10 w 100 \(y) m 200 \(y) l 300 \(y) l S"
        // Collide with the other stroke and a pre-existing source annotation.
        return PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:\(page):ink", layerID: 7, page: page,
            bounds: CGRect(x: 90, y: y - 10, width: 220, height: 20),
            appearance: PDFAppearanceDraft(content: Data(path.utf8) + Data(repeating: 32, count: 300)),
            colour: rgb, inkList: [points], lineWidth: 10)
    }

    /// Editors redraw /InkList after a style change, without the original appearance.
    static func checkEditablePaths() {
        func path(_ points: [CGPoint], trim: Bool = false) -> [CGPoint] {
            PDFAnnotationDraft.editablePath(points, trimStart: trim, trimEnd: trim, width: 4).points
        }
        let line = (0...10).map { CGPoint(x: $0, y: 0) }
        precondition(path(line) == [line[0], line[10]])
        precondition(path(line, trim: true) == [line[2], line[8]])
        precondition(path(line + line.dropLast().reversed()) == [line[0], line[10], line[0]])
        let dot = path([line[0]])
        precondition(dot.count == 2 && dot[0] != dot[1])

        // Intersecting a long straight line with a mask may leave just its endpoints.
        let sparse = [line[0], line[10]]
        precondition(path(sparse, trim: true) == [line[2], line[8]])
        let oneCut = PDFAnnotationDraft.editablePath(sparse, trimStart: true, trimEnd: false, width: 4)
        precondition(oneCut.points == [line[2], line[10]])
        // On iPad Core Graphics reduced the straight part to a single
        // segment but retained the small taper on the edge of a marker.
        let taper = [line[0], line[8], line[9], line[10]]
        precondition(path(taper, trim: true) == [line[2], line[8]])
        precondition(path(taper.reversed(), trim: true) == [line[8], line[2]])
        let corners = [line[0], line[10], CGPoint(x: 10, y: 7)]
        precondition(path(corners, trim: true) == [line[2], line[10], CGPoint(x: 10, y: 5)])
        let sameSegment = [line[0], line[1], line[9], line[10]]
        precondition(path(sameSegment, trim: true) == [line[2], line[8]])
        let diagonal = PDFAnnotationDraft.editablePath([.zero, CGPoint(x: 6, y: 8)],
                                                        trimStart: true, trimEnd: true, width: 10)
        precondition(diagonal.points.first == CGPoint(x: 3, y: 4))

        let short = [line[0], line[1]]
        let both = PDFAnnotationDraft.editablePath(short, trimStart: true, trimEnd: true, width: 4)
        precondition(both.points.first?.x == 0.5 && both.width == 1)
        for start in [false, true] {
            let one = PDFAnnotationDraft.editablePath(short, trimStart: start, trimEnd: !start, width: 4)
            precondition(one.points.first == (start ? short.last : short.first) && one.width == 2)
        }
        let nib = PDFAnnotationDraft.editablePath([line[0]], trimStart: true, trimEnd: true, width: 4)
        precondition(nib.width == 4 && nib.points == dot)
        let long = PDFAnnotationDraft.editablePath(line, trimStart: true, trimEnd: true, width: 4)
        precondition(long.width == 4)

        // At a one-unit sample stride, checking only the newest point can
        // flatten this whole arc, displacing its midpoint by eight units.
        let arc = (0...800).map { i -> CGPoint in
            let angle = Double(i) / 10_000
            return CGPoint(x: 10_000 * sin(angle), y: 10_000 * (1 - cos(angle)))
        }
        let editable = path(arc)
        precondition(editable.first == arc.first && editable.last == arc.last)
        var segment = 0
        for point in arc {
            while point.x > editable[segment + 1].x { segment += 1 }
            let a = editable[segment], b = editable[segment + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let error = abs(dx * (point.y - a.y) - dy * (point.x - a.x)) / hypot(dx, dy)
            precondition(error <= 0.05, "Editable ink drifted from its appearance")
        }
    }

    /// The Core Graphics adapter supplies the clipped cross sections on
    /// device. Here the analytic mask is two rectangles above the centreline.
    static func edgeDraft() -> PDFAnnotationDraft {
        let samples: [PDFInkEdge.Sample] = (200...750).map { (CGPoint(x: $0, y: 400), 16) }
        let bounds = CGRect(x: 350, y: 390, width: 250, height: 6)
        var probes = 0
        let edge = PDFInkEdge.project(samples, bounds: bounds) { a, b in
            probes += 1
            precondition(a.y == 392 && b.y == 408)
            guard (350...460).contains(a.x) || (500...600).contains(a.x) else { return [] }
            return [(a, CGPoint(x: a.x, y: 396))]
        }!
        precondition(edge.width == 4 && edge.paths.count == 2 && probes < 270)
        precondition(PDFInkEdge.project(samples, bounds: bounds) { _, _ in [] } == nil)

        // A rotated stroke can have disjoint edges on both sides of the same nib.
        let vertical: [PDFInkEdge.Sample] = (0...20).map { (CGPoint(x: 100, y: $0), 12) }
        let two = PDFInkEdge.project(vertical, bounds: CGRect(x: 94, y: 0, width: 12, height: 20)) { a, b in
            [(a, CGPoint(x: 104, y: a.y)), (b, CGPoint(x: 96, y: b.y))]
        }!
        precondition(two.paths.count == 2 && two.width == 2)
        precondition(two.paths[0].allSatisfy { $0.x == 105 } && two.paths[1].allSatisfy { $0.x == 95 })

        let lines = edge.paths.map { run in
            // Model Core Graphics retaining a few short segments by a cut.
            let sparse = [run[0]] + run.suffix(4)
            return PDFAnnotationDraft.editablePath(sparse, trimStart: true, trimEnd: true, width: edge.width).points
        }
        return PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:1:edge", layerID: 7, page: 1, bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(
                "350 390 110 6 re 500 390 100 6 re W n 1 1 0 RG 16 w 1 J 200 400 m 750 400 l S".utf8)),
            colour: [1, 1, 0], inkList: lines, lineWidth: Double(edge.width))
    }

    /// Supply the analytic cut in stroke space. The appearance clips the full nib,
    /// while an editor must reconstruct the notch with three overlapping paths.
    static func notchedDraft() -> PDFAnnotationDraft {
        let samples: [PDFInkEdge.Sample] = [(CGPoint(x: 100, y: 800), 16), (CGPoint(x: 400, y: 800), 16)]
        let line = PDFInkEdge.notchedLine(samples) { _, _ in
            [CGPoint(x: 160, y: 792), CGPoint(x: 320, y: 792),
             CGPoint(x: 320, y: 796), CGPoint(x: 160, y: 796)]
        }!
        let content = "92 792 316 16 re 160 792 160 4 re W* n 1 1 0 RG 16 w 1 J 100 800 m 400 800 l S"
        return PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:2:notch", layerID: 7, page: 2,
            bounds: CGRect(x: 92, y: 792, width: 316, height: 16),
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: 0.5),
            colour: [1, 1, 0], inkList: line.paths, lineWidth: Double(line.width))
    }

    /// One connected even-odd lasso mask with a punched-out centre.
    /// Its cross sections through an interrupted, pressure-varying nib
    /// have unequal widths despite both edges belonging to one stroke.
    static func pressureHoleDraft() -> PDFAnnotationDraft {
        let samples: [PDFInkEdge.Sample] = (100...400).map { x in
            (CGPoint(x: x, y: 600), x <= 340 ? 24 : 20)
        }
        let bounds = CGRect(x: 80, y: 584, width: 340, height: 32)
        let edge = PDFInkEdge.project(samples, bounds: bounds) { a, b in
            return [(a, CGPoint(x: a.x, y: 597)), (CGPoint(x: b.x, y: 609), b)]
        }!.clippingSegments { [($0, $1)] }!
        precondition(edge.paths.count == 2 && edge.width == 7)
        let paths = edge.paths.map {
            PDFAnnotationDraft.editablePath($0, trimStart: true, trimEnd: true, width: edge.width).points
        }
        let support = PDFInkEdge.rectangularSupport(samples)!
        precondition(support.horizontal)
        let punched = CGRect(x: 85, y: 597, width: 330, height: 12)
        let regions = [
            CGRect(x: 85, y: 584, width: 330, height: punched.minY - 584),
            CGRect(x: 85, y: punched.maxY, width: 330, height: 616 - punched.maxY),
        ].map { $0.intersection(support.bounds) }
        let bands = PDFInkEdge.RectangularBands(regions: regions, horizontal: support.horizontal)
        let packed = bands.packed(forScale: 0.7)!
        precondition(packed.paths.count == 8)
        let radius = packed.width / 2
        for path in packed.paths {
            let footprint = CGRect(x: path[0].x - radius, y: path[0].y - radius,
                                   width: path[1].x - path[0].x + 2 * radius, height: packed.width)
            precondition(regions.contains { $0.contains(footprint) })
        }
        precondition(zip(packed.paths, packed.paths.dropFirst()).allSatisfy {
            $1[0].y - $0[0].y > packed.width
        })
        let vertical = samples.map { (CGPoint(x: $0.location.y, y: $0.location.x), $0.width) }
        precondition(PDFInkEdge.rectangularSupport(vertical)?.horizontal == false)
        let turnedBands = PDFInkEdge.RectangularBands(regions: regions.map {
            CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width)
        }, horizontal: false)
        precondition(turnedBands.packed(forScale: 0.7)?.paths == packed.paths.map {
            $0.map { CGPoint(x: $0.y, y: $0.x) }
        })
        precondition(PDFInkEdge.rectangularSupport(samples.reversed())?.bounds == support.bounds)
        precondition(PDFInkEdge.rectangularSupport(samples + [samples[0]]) == nil)
        precondition(bands.packed(forScale: 0.01) == nil)
        let tooWide = PDFInkEdge.RectangularBands(regions: [regions[0].insetBy(dx: 0, dy: -5), regions[1]],
                                                  horizontal: true)
        precondition(tooWide.packed(forScale: 0.7) == nil)
        let content = """
            80 584 340 32 re 85 597 330 12 re W* n
            1 1 0 RG 1 J 24 w 100 600 m 340 600 l S
            20 w 340 600 m 400 600 l S
            """
        return PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:1:pressure-hole", layerID: 7, page: 1, bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: 0.5),
            colour: [1, 1, 0], inkList: paths, lineWidth: Double(edge.width), inkBands: bands)
    }

    static func checkFlate() throws {
        let digits = Array("123456789".utf8)
        // zlib with big-endian Adler-32 0x091e01de, plus legacy raw DEFLATE.
        let fixture: [UInt8] = [120,156,51,52,50,54,49,53,51,183,176,4,0,9,30,1,222]
        let raw = Array(fixture.dropFirst(2).dropLast(4))
        for stream in [fixture, raw, fixture + [13, 10]] {
            let decoded = try PDFFlate.inflate(stream)
            precondition(decoded == digits)
        }
        let compressed = PDFFlate.compress(Data(digits))
        precondition(compressed?.suffix(4) == Data(fixture.suffix(4)))
        for bad in [[], [1], Array(fixture.dropLast()), Array(fixture.dropLast()) + [0],
                    fixture + [42], Array(raw.dropLast()), raw + [42]] {
            precondition((try? PDFFlate.inflate(bad)) == nil)
        }
    }

    /// Repeat a stamp across a visible and hidden layer, then vary the mask
    /// and tint independently. Only identical image data may share a stream.
    static func checkRepeatedStamps(file: PDFFile, stamp: PDFAnnotationDraft, layers: [PDFLayerDraft]) throws {
        var export = PDFAnnotationExport(layers: layers, aspect: .standard)
        var copy = stamp
        copy.appearance.images["Cue"]!.alpha = Data(repeating: 128, count: 256)
        for page in 0..<4 {
            var mark = copy
            mark.page = page
            mark.layerID = layers[page % 2].id
            if page == 2 { mark.appearance.images["Cue"]!.alpha = nil }
            if page == 3 { mark.appearance.images["Cue"]!.rgb[0] = 255 }
            export.annotations.append(mark)
        }
        let delta = try PDFAnnotationWriter.update(for: file, export: export, compress: PDFFlate.compress)
        let result = try PDFFile(bytes: file.bytes + delta)
        let pages = try result.pages()
        var forms = Set<PDFReference>()
        var images: [PDFReference] = []
        let groups = result.optionalContent
        for (page, draft) in export.annotations.enumerated() {
            let last = result.resolve(pages[page].dictionary["Annots"]).array?.last
            let annotation = result.resolve(last).dictionary!
            let layer = annotation["OC"]!
            precondition((page.isMultiple(of: 2) ? groups.on : groups.off).contains(layer))
            let form = annotation["AP"]!.dictionary!["N"]!.reference!
            precondition(forms.insert(form).inserted)
            let resources = result.object(form).dictionary!["Resources"]!.dictionary!
            let image = resources["XObject"]!.dictionary!["Cue"]!.reference!
            let hasMask = result.object(image).dictionary!["SMask"] != nil
            precondition(hasMask == (draft.appearance.images["Cue"]!.alpha != nil))
            images.append(image)
        }
        precondition(images[0] == images[1] && Set(images).count == 3)
    }

    static func checkStreamBody(_ file: PDFFile) throws {
        var update = PDFUpdate(file: file)
        let payload = Data([0, 255, 13, 10])
        let ref = update.addStream(PDFDictionary(["Length": .integer(1), "Label": .text("test")]), data: payload)
        let delta = update.serialized(file: file, baseLength: file.bytes.count, trailer: PDFDictionary())
        let reopened = try PDFFile(bytes: file.bytes + delta)
        precondition(reopened.usesXRefStreams == file.usesXRefStreams)
        let stream = try reopened.fetch(ref, includingStream: true).stream!
        precondition(stream.data == payload && stream.dictionary["Label"] == .text("test"))
        // The encrypted fixture uses AES with a 16-byte IV and one padded block.
        precondition(stream.dictionary["Length"]?.integer == (file.isEncrypted ? 32 : payload.count))
    }

    static func filledShapes(page: Int) -> [PDFAnnotationDraft] {
        func red(_ type: PDFAnnotationDraft.Subtype, x: CGFloat, path: String) -> PDFAnnotationDraft {
            PDFAnnotationDraft(
                subtype: type, name: "volti:7:\(page):\(type.rawValue)", layerID: 7, page: page,
                bounds: CGRect(x: x, y: 60, width: 160, height: 80),
                appearance: PDFAppearanceDraft(content: Data("1 0 0 rg \(path) f".utf8)), colour: [1, 0, 0])
        }
        return [
            red(.square, x: 400, path: "400 60 160 80 re"),
            red(.circle, x: 640, path: """
                720 60 m 764.18 60 800 77.91 800 100 c 800 122.09 764.18 140 720 140 c
                675.82 140 640 122.09 640 100 c 640 77.91 675.82 60 720 60 c h
                """),
        ]
    }

    /// One 24-unit stroke, clipped into a short piece and a long one, plus a true tap.
    static func fragmentDrafts() -> [PDFAnnotationDraft] {
        let spans: [[PDFInkEdge.Sample]] = [500...512, 550...650].map { range in
            range.map { (CGPoint(x: $0, y: 480), 24) }
        }
        let masks = [CGRect(x: 550, y: 460, width: 100, height: 40), CGRect(x: 500, y: 460, width: 12, height: 40)]
        let paths = spans.map { PDFAnnotationDraft.editablePath($0.map(\.location), trimStart: true, trimEnd: true, width: 24) }
        let widths = paths.map(\.width)
        let order = PDFInkEdge.separateMasks(spans, widths: widths, masks: masks)
        precondition(widths == [12, 24] && order == [1, 0])
        precondition(PDFInkEdge.separateMasks(spans, widths: [24, 24], masks: masks) == nil)
        let close = [masks[0].offsetBy(dx: -30, dy: 0), masks[1]]
        precondition(PDFInkEdge.separateMasks(spans, widths: widths, masks: close) == nil)

        var drafts = order!.enumerated().map { i, index in
            let mask = masks[index]
            let clip = "\(mask.minX) 460 \(mask.width) 40 re W n"
            let line = "1 0 0 RG 24 w 1 J \(mask.minX) 480 m \(mask.maxX) 480 l S"
            return PDFAnnotationDraft(
                subtype: .ink, name: "piece-\(i)", layerID: 7, page: 1, bounds: mask,
                appearance: PDFAppearanceDraft(content: Data("\(clip) \(line)".utf8)),
                colour: [1, 0, 0], inkList: [paths[i].points], lineWidth: Double(widths[i]))
        }
        let tap = PDFAnnotationDraft.editablePath([CGPoint(x: 506, y: 600)], trimStart: false, trimEnd: false, width: 24)
        drafts.append(PDFAnnotationDraft(
            subtype: .ink, name: "tap", layerID: 7, page: 1, bounds: CGRect(x: 493, y: 587, width: 26, height: 26),
            appearance: PDFAppearanceDraft(content: Data("1 0 0 RG 24 w 1 J 506 600 m 506 600 l S".utf8)),
            colour: [1, 0, 0], inkList: [tap.points], lineWidth: Double(tap.width)))
        return drafts
    }

    static func main() throws {
        try checkFlate()
        checkEditablePaths()
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let bytes = try Data(contentsOf: input)
        let file = try PDFFile(bytes: Array(bytes))
        try checkStreamBody(file)
        let pages = try file.pages()
        precondition(pages.count == 5)
        var export = PDFAnnotationExport(layers: [
            PDFLayerDraft(id: 7, name: "Fresh ink", isVisible: true),
            PDFLayerDraft(id: 8, name: "Directions", isVisible: false),
        ])
        for page in 0..<4 {
            export.annotations.append(ink(page: page, y: 100, rgb: [1, 0, 0]))
            export.annotations.append(ink(page: page, y: 200, rgb: [0, 0, 1]))
            export.annotations += filledShapes(page: page)
        }
        // Same opacity on a highlighter and an ordinary pen crossing white and black.
        for (y, blend) in [(500, "multiply"), (600, "normal")] {
            var stroke = ink(page: 2, y: y, rgb: [1, 1, 0])
            stroke.name = "volti:7:2:\(blend)"
            stroke.appearance.opacity = 0.5
            stroke.appearance.multiply = blend == "multiply"
            export.annotations.append(stroke)
        }
        export.annotations.append(notchedDraft())
        export.annotations.append(edgeDraft())
        export.annotations.append(pressureHoleDraft())
        export.annotations += fragmentDrafts()
        // A narrow lasso lifted twelve units from the middle of a thick
        // horizontal stroke. The AP clips it exactly until an editor rebuilds it.
        let span = (500...512).map { CGPoint(x: $0, y: 300) }
        let short = PDFAnnotationDraft.editablePath(span, trimStart: true, trimEnd: true, width: 24)
        export.annotations.append(PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:1:short", layerID: 7, page: 1,
            bounds: CGRect(x: 487, y: 287, width: 38, height: 26),
            appearance: PDFAppearanceDraft(content: Data(
                "500 288 12 24 re W n 1 0 0 RG 24 w 1 J 500 300 m 512 300 l S".utf8)),
            colour: [1, 0, 0], inkList: [short.points], lineWidth: Double(short.width)))
        // One partially erased diagonal on the cropped, rotated fourth page.
        export.annotations.append(PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:3:split", layerID: 7, page: 3,
            bounds: CGRect(x: 490, y: 290, width: 300, height: 160),
            appearance: PDFAppearanceDraft(content: Data(
                "1 0 1 RG 10 w 1 J 500 300 m 620 360 l 660 380 m 780 440 l S".utf8)),
            colour: [1, 0, 1], inkList: [
                [CGPoint(x: 500, y: 300), CGPoint(x: 620, y: 360)],
                [CGPoint(x: 660, y: 380), CGPoint(x: 780, y: 440)],
            ], lineWidth: 10))
        export.annotations.append(PDFAnnotationDraft(
            subtype: .freeText, name: "volti:8:0:text", layerID: 8, page: 0,
            bounds: CGRect(x: 110, y: 360, width: 300, height: 60),
            appearance: PDFAppearanceDraft(content: Data("110 360 300 60 re S".utf8)),
            contents: "Après le refrain ♯", colour: [0, 0, 0], fontSize: 28, fontFamily: "Times New Roman"))
        export.annotations.append(PDFAnnotationDraft(
            subtype: .stamp, name: "volti:7:0:stamp", layerID: 7, page: 0,
            bounds: CGRect(x: 140, y: 500, width: 50, height: 50),
            appearance: PDFAppearanceDraft(
                content: Data("50 0 0 50 140 500 cm /Cue Do".utf8),
                images: ["Cue": PDFImageDraft(width: 16, height: 16,
                    rgb: Data(Array(repeating: [UInt8(0), 128, 0], count: 256).joined()),
                    alpha: nil)]),
            contents: "Cue", stampName: "Approved"))

        try checkRepeatedStamps(file: file, stamp: export.annotations.last!, layers: export.layers)
        let delta = try PDFAnnotationWriter.update(for: file, export: export, compress: PDFFlate.compress)
        precondition(!delta.isEmpty && Data(file.bytes) == bytes)
        try (bytes + delta).write(to: output, options: .withoutOverwriting)
        let reopened = try PDFFile(url: output)
        let resultPages = try reopened.pages()
        precondition(resultPages.map(\.geometry) == pages.map(\.geometry))
        precondition(resultPages[4].dictionary == pages[4].dictionary)
        let previous = file.catalog[PDFAnnotationWriter.markerKey]?.integer ?? 0
        precondition(reopened.catalog[PDFAnnotationWriter.markerKey]?.integer == previous + export.annotations.count)
        export.annotations[0].page = pages.count
        do {
            _ = try PDFAnnotationWriter.update(for: file, export: export, compress: PDFFlate.compress)
            preconditionFailure("Out-of-range page was silently accepted")
        } catch is PDFError {}
        let untouched = try Data(contentsOf: input)
        precondition(untouched == bytes)
    }
}
