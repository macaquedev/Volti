import CoreText
import PencilKit
import UIKit

/// Builds PDF annotation drafts that draw exactly what `AnnotationRenderer` draws, in page space.
@MainActor
enum AnnotationAppearance {
    static func name(layerID: Int64, page: Int, kind: String) -> String {
        "\(PDFAnnotationWriter.namePrefix)\(layerID):\(page):\(kind)"
    }

    // MARK: Ink

    private typealias InkSample = PDFInkEdge.Sample

    static func ink(_ stroke: PKStroke, layerID: Int64, page: Int, index: Int) -> [PDFAnnotationDraft] {
        let path = stroke.path
        guard !path.isEmpty else { return [] }
        var transform = stroke.transform
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        guard scale.isFinite, scale > 0 else { return [] }
        let full = CGFloat.zero...CGFloat(path.count - 1)
        let id = name(layerID: layerID, page: page, kind: "ink:\(index)")
        var ranges = [full]
        var clip: CGPath?
        var rule: CGPathFillRule = .winding
        if let mask = stroke.mask {
            guard let region = mask.cgPath.copy(using: &transform), !region.isEmpty else { return [] }
            if let filled = filledShape(stroke, path: mask, region: region, id: id, layerID: layerID, page: page) {
                return [filled]
            }
            ranges = stroke.maskedPathRanges
            rule = mask.usesEvenOddFillRule ? .evenOdd : .winding
            clip = region
        }

        // A lasso can leave disconnected nib edges alongside ordinary ink.
        // An InkList has only one width, so give such islands their own drafts.
        var parts: [CGPath] = []
        if let clip {
            var contours = 0
            clip.applyWithBlock { if $0.pointee.type == .moveToPoint { contours += 1 } }
            if contours > 1 { parts = clip.componentsSeparated(using: rule) }
        }
        let edges = PDFInkEdge.edgeComponents(count: parts.count, ranges: ranges) { t in
            let point = path.interpolatedPoint(at: t).location.applying(transform)
            return parts.firstIndex { $0.contains(point) }
        }
        // Sample the full path at most once, and only when recovering edges.
        let samples = ranges.isEmpty || !edges.isEmpty
            ? inkSamples(stroke, in: full, transform: transform, scale: scale, edgeOnly: true) : nil
        var drafts: [PDFAnnotationDraft] = []
        if !edges.isEmpty {
            let retained = CGMutablePath()
            for (i, part) in parts.enumerated() {
                if edges.contains(i), let draft = inkDrafts(
                    stroke, layerID: layerID, page: page, id: "\(id):edge:\(i)",
                    scale: scale, clip: part, ranges: [], edgeSamples: samples
                ).first {
                    drafts.append(draft)
                } else {
                    retained.addPath(part)
                }
            }
            if !drafts.isEmpty {
                if ranges.isEmpty {
                    drafts[0].name = id
                    return drafts
                }
                clip = retained
                rule = .winding
            }
        }
        let primary = inkDrafts(stroke, layerID: layerID, page: page, id: id, scale: scale,
                                clip: clip, rule: rule, components: edges.isEmpty ? parts : [],
                                ranges: ranges, edgeSamples: ranges.isEmpty ? samples : nil)
        return primary + drafts
    }

    /// Round caps would fill erased corners when another editor regenerates
    /// an InkList. Export intact fills natively and keep the exact clipped
    /// vector outline as a movable stamp after cutting or erasing a shape.
    private static func filledShape(_ stroke: PKStroke, path: UIBezierPath, region: CGPath,
                                    id: String, layerID: Int64, page: Int) -> PDFAnnotationDraft? {
        guard let kind = ShapeFill.Kind(rawValue: stroke.randomSeed),
              stroke.ink.inkType == .pen, stroke.path.count == 2,
              let first = stroke.path.first, let last = stroke.path.last,
              first.size == last.size,
              let box = ShapeFill.coveredBox(from: first.location, to: last.location, pointSize: first.size),
              box.insetBy(dx: -0.001, dy: -0.001).contains(path.cgPath.boundingBoxOfPath) else { return nil }
        let rule: CGPathFillRule = path.usesEvenOddFillRule ? .evenOdd : .winding
        let t = stroke.transform
        let upright = (t.b == 0 && t.c == 0) || (t.a == 0 && t.d == 0)
        let intact = upright && {
            if let points = polygon(path.cgPath), kind.matchesSavedContour(points, in: box) { return true }
            let mask = path.cgPath.normalized(using: rule)
            let source = kind.path(in: box)
            return !mask.isEmpty && source.subtracting(mask).isEmpty && mask.subtracting(source).isEmpty
        }()
        let colour = RGBA(stroke.ink.color)
        let op = path.usesEvenOddFillRule ? "f*" : "f"
        let content = "\(rgb(colour)) rg\n\(operators(region)) \(op)"
        var draft = draft(content: content, bounds: region.boundingBoxOfPath, opacity: colour.alpha)
        draft.name = id
        draft.layerID = layerID
        draft.page = page
        if intact {
            draft.subtype = kind == .ellipse ? .circle : .square
            draft.colour = [colour.red, colour.green, colour.blue]
        }
        return draft
    }

    private static func inkDrafts(
        _ stroke: PKStroke, layerID: Int64, page: Int, id: String, scale: CGFloat,
        clip: CGPath?, rule: CGPathFillRule = .winding, components: [CGPath] = [],
        ranges: [ClosedRange<CGFloat>], edgeSamples: [InkSample]?
    ) -> [PDFAnnotationDraft] {
        let full = CGFloat.zero...CGFloat(stroke.path.count - 1)
        let transform = stroke.transform
        let colour = RGBA(stroke.ink.color)
        var content = "\(rgb(colour)) RG 1 J 1 j\n"
        var edge: PDFInkEdge?
        if let clip {
            if let edgeSamples {
                edge = inkEdge(edgeSamples, in: clip.normalized(using: rule))
                guard edge != nil else { return [] }
            }
            content += operators(clip) + (rule == .evenOdd ? "\nW* n\n" : "\nW n\n")
        }

        var spans: [(range: ClosedRange<CGFloat>, samples: [InkSample])] = []
        var widthSum: CGFloat = 0
        var count = 0
        var bounds = CGRect.null
        let drawingRanges = edge == nil ? ranges : [full]
        for range in drawingRanges where range.overlaps(full) {
            let visible = range.clamped(to: full)
            let samples = edgeSamples ?? inkSamples(stroke, in: visible, transform: transform, scale: scale, edgeOnly: false)
            guard let first = samples.first else { continue }
            spans.append((visible, samples))
            var runWidth = first.width
            content += "\(format(runWidth)) w \(point(first.location)) m"
            // A zero-length segment with round caps paints a dot in a PDF.
            if samples.count == 1 { content += " \(point(first.location)) l" }
            for (previous, sample) in zip(samples, samples.dropFirst()) {
                let width = (previous.width + sample.width) / 2
                if abs(width - runWidth) > max(0.05, runWidth * 0.04) {
                    runWidth = width
                    content += " S\n\(format(width)) w \(point(previous.location)) m"
                }
                content += " \(point(sample.location)) l"
            }
            content += " S\n"
            for sample in samples {
                let radius = sample.width / 2 + 1
                bounds = bounds.union(CGRect(origin: sample.location, size: .zero).insetBy(dx: -radius, dy: -radius))
                widthSum += sample.width
            }
            count += samples.count
        }
        guard count > 0 else { return [] }

        // PDF editors regenerate the appearance using one width and round caps.
        // Each erased gap must also exist in InkList, independently of the AP clip.
        let width: CGFloat
        let paths: [(points: [CGPoint], width: CGFloat)]
        var bands: PDFInkEdge.RectangularBands?
        if let edge, let clip {
            bounds = bounds.intersection(clip.boundingBoxOfPath)
            guard !bounds.isEmpty else { return [] }
            width = edge.width
            if edge.paths.count == 2, let edgeSamples {
                bands = rectangularBands(edgeSamples, mask: clip.normalized(using: rule), editableWidth: width)
            }
            paths = edge.paths.map {
                PDFAnnotationDraft.editablePath($0, trimStart: true, trimEnd: true, width: width)
            }
        } else if spans.count == 1, spans[0].range == full, let clip,
                  let notch = PDFInkEdge.notchedLine(spans[0].samples, cut: { normal, envelope in
                      guard polygon(clip) != nil, let mask = aligned(clip, normal: normal) else { return nil }
                      let body = CGPath(rect: envelope, transform: nil)
                      return polygon(body.subtracting(mask.normalized(using: rule)))
                  }) {
            width = notch.width
            paths = notch.paths.map { ($0, notch.width) }
        } else {
            width = widthSum / CGFloat(count)
            let lines = clip.flatMap { clip in
                PDFInkEdge.clippedLines(spans.map(\.samples)) { normal in
                    let masks = spans.count == 1 ? [clip] : components
                    guard masks.count == spans.count else { return [] }
                    return masks.compactMap { mask in
                        guard let box = aligned(mask, normal: normal)?.boundingBoxOfPath,
                              !box.isEmpty else { return nil }
                        return box.minY...box.maxY
                    }
                }
            }
            paths = spans.enumerated().map { index, span in
                PDFAnnotationDraft.editablePath(lines?.paths[index] ?? span.samples.map(\.location),
                                                trimStart: span.range.lowerBound > 0,
                                                trimEnd: span.range.upperBound < full.upperBound,
                                                width: lines?.width ?? width)
            }
        }
        let editableWidth = paths.lazy.map { $0.width }.max() ?? width
        // A shared border can grow a short fragment back across an erased gap.
        // Each child has a single clip and no further components to split.
        if !components.isEmpty, let indices = PDFInkEdge.separateMasks(
            spans.map(\.samples), widths: paths.map(\.width), masks: components.map(\.boundingBoxOfPath)
        ) {
            var separate: [PDFAnnotationDraft] = []
            for (i, index) in indices.enumerated() {
                let name = i == 0 ? id : "\(id):fragment:\(i)"
                guard let part = inkDrafts(stroke, layerID: layerID, page: page, id: name, scale: scale,
                                           clip: components[index], ranges: [spans[i].range], edgeSamples: nil).first
                else { break }
                separate.append(part)
            }
            if separate.count == spans.count { return separate }
        }
        // A translucent monoline is ordinary ink over the sheet. Multiply
        // would make a yellow stroke vanish entirely over black notation.
        let marker = stroke.ink.inkType == .marker
        return [PDFAnnotationDraft(
            subtype: .ink, name: id, layerID: layerID, page: page,
            bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: min(1, colour.alpha), multiply: marker),
            colour: [colour.red, colour.green, colour.blue], inkList: paths.map { $0.points },
            lineWidth: Double(editableWidth), inkBands: bands)]
    }

    private static func rectangularBands(_ samples: [InkSample], mask: CGPath,
                                         editableWidth: CGFloat) -> PDFInkEdge.RectangularBands? {
        guard let support = PDFInkEdge.rectangularSupport(samples) else { return nil }
        let rectangle = CGPath(rect: support.bounds, transform: nil)
        let parts = rectangle.intersection(mask).componentsSeparated(using: .winding)
        guard parts.count == 2 else { return nil }
        let boxes = parts.map(\.boundingBoxOfPath)
        for (part, box) in zip(parts, boxes) {
            // Bounding boxes alone would bridge a notch, interior hole, or slanted cut.
            guard !box.isEmpty, CGPath(rect: box, transform: nil).subtracting(part).isEmpty else { return nil }
            guard support.horizontal
                ? box.minX == support.bounds.minX && box.maxX == support.bounds.maxX
                : box.minY == support.bounds.minY && box.maxY == support.bounds.maxY
            else { return nil }
        }
        let smallest = boxes.map { support.horizontal ? $0.height : $0.width }.min() ?? 0
        guard smallest < editableWidth - 0.01 else { return nil }
        return PDFInkEdge.RectangularBands(regions: boxes, horizontal: support.horizontal)
    }

    private static func aligned(_ mask: CGPath, normal: CGPoint) -> CGPath? {
        var rotation = CGAffineTransform(a: normal.y, b: normal.x, c: -normal.x, d: normal.y, tx: 0, ty: 0)
        return mask.copy(using: &rotation)
    }

    /// Reject curved, disjoint or complex gaps rather than joining them.
    private static func polygon(_ path: CGPath) -> [CGPoint]? {
        var points: [CGPoint] = []
        var valid = true
        path.applyWithBlock { element in
            guard valid else { return }
            switch element.pointee.type {
            case .moveToPoint where points.isEmpty, .addLineToPoint where points.count < 64:
                points.append(element.pointee.points[0])
            case .closeSubpath: break
            default: valid = false
            }
        }
        return valid ? points : nil
    }

    private static func inkEdge(_ samples: [InkSample], in mask: CGPath) -> PDFInkEdge? {
        func intersections(_ a: CGPoint, _ b: CGPoint, in area: CGPath) -> [(CGPoint, CGPoint)] {
            let line = CGMutablePath()
            line.move(to: a)
            line.addLine(to: b)
            var segments: [(CGPoint, CGPoint)] = []
            var previous = a
            line.lineIntersection(area).applyWithBlock { element in
                switch element.pointee.type {
                case .moveToPoint:
                    previous = element.pointee.points[0]
                case .addLineToPoint:
                    let next = element.pointee.points[0]
                    segments.append((previous, next))
                    previous = next
                default: break
                }
            }
            return segments
        }
        func clippedNib(_ sample: InkSample) -> CGPath {
            let radius = sample.width / 2
            let nib = CGRect(origin: sample.location, size: .zero).insetBy(dx: -radius, dy: -radius)
            return mask.intersection(CGPath(ellipseIn: nib, transform: nil))
        }
        var bounds = mask.boundingBoxOfPath
        if samples.count == 1, let dot = samples.first {
            // Aim the cross-section into the actual surviving nib, even when
            // most of the lasso is outside the dot.
            bounds = clippedNib(dot).boundingBoxOfPath
            guard !bounds.isEmpty else { return nil }
        }
        let intersect = { (a: CGPoint, b: CGPoint) in intersections(a, b, in: mask) }
        if let edge = PDFInkEdge.project(samples, bounds: bounds, intersect: intersect) {
            return edge.clippingSegments(intersect: intersect)
        }
        // An isolated cap or a thin slice can fall between all cross-sections.
        guard let nib = PDFInkEdge.nearestNib(samples, to: bounds) else { return nil }
        let visible = clippedNib(nib)
        return PDFInkEdge.isolated(bounds: visible.boundingBoxOfPath) { intersections($0, $1, in: visible) }
    }

    private static func inkSamples(_ stroke: PKStroke, in range: ClosedRange<CGFloat>,
                                   transform: CGAffineTransform, scale: CGFloat, edgeOnly: Bool) -> [InkSample] {
        let path = stroke.path
        let usesRadius = stroke.ink.inkType == .pen || stroke.ink.inkType == .monoline
        var samples: [InkSample] = []
        func append(_ sample: PKStrokePoint) {
            let location = sample.location.applying(transform)
            let diameter = usesRadius ? BrushSize.diameter(forPointSize: sample.size.width) : sample.size.width
            let width = max(0.1, diameter * scale)
            if let last = samples.last, hypot(location.x - last.location.x, location.y - last.location.y) < 0.001 {
                samples[samples.count - 1] = (location, max(width, last.width))
            } else {
                samples.append((location, width))
            }
        }
        append(path.interpolatedPoint(at: range.lowerBound))
        if range.lowerBound < range.upperBound {
            // Stride in page units and include fractional mask boundaries even
            // for spans shorter than one step. The iterator can include both ends.
            for (index, sample) in path.interpolatedPoints(in: range, by: .distance(1 / scale)).enumerated() {
                if edgeOnly && index == PDFInkEdge.sampleLimit {
                    // Bound the number of mask intersections on unusually long
                    // paths without dropping the end of the stroke.
                    samples.removeAll(keepingCapacity: true)
                    let step = (range.upperBound - range.lowerBound) / CGFloat(PDFInkEdge.sampleLimit)
                    for i in 0..<PDFInkEdge.sampleLimit {
                        append(path.interpolatedPoint(at: range.lowerBound + CGFloat(i) * step))
                    }
                    break
                }
                append(sample)
            }
            append(path.interpolatedPoint(at: range.upperBound))
        }
        return samples
    }

    // MARK: Marks

    static func mark(_ mark: AnnotationMark, layerID: Int64, page: Int) -> PDFAnnotationDraft? {
        // Apply the same local-to-page transform to vector outlines and raster
        // fallback. Keep the editable FreeText/Stamp object and its contents.
        var local = mark
        local.orientation = nil
        guard var draft = localMark(local, layerID: layerID, page: page) else { return nil }
        guard let orientation = mark.orientation else { return draft }
        let transform = mark.localToPage
        let matrix = PDFSerializer.matrix([transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty])
        var content = Data("q \(matrix) cm\n".utf8)
        content.append(draft.appearance.content)
        content.append(contentsOf: "\nQ".utf8)
        draft.appearance.content = content
        draft.bounds = draft.bounds.applying(transform)
        draft.textBounds = draft.textBounds?.applying(transform)
        draft.fontSize = draft.fontSize.map { $0 * orientation.scale }
        draft.clockwiseRotation = orientation.degrees
        return draft
    }

    private static func localMark(_ mark: AnnotationMark, layerID: Int64, page: Int) -> PDFAnnotationDraft? {
        let colour = mark.kind == .stamp && mark.tinted == false ? RGBA.black : RGBA(hex: mark.colour)
        let name = name(layerID: layerID, page: page, kind: "mark:\(mark.id ?? 0)")
        let centre = CGPoint(x: mark.x, y: mark.y)
        switch mark.kind {
        case .text:
            let layout = AnnotationTextLayout(mark)
            let lines = layout.lines
            guard var draft = glyphDraft(lines, font: mark.font, colour: colour)
                    ?? rasterDraft(mark, colour: colour) else { return nil }
            draft.bounds = draft.bounds.union(layout.box)
            draft.textBounds = PDFAnnotationDraft.editableTextBounds(
                layout.box.inset(by: layout.insets), within: draft.bounds,
                baselines: lines.map(\.baseline.y), fontSize: mark.size)
            draft.subtype = .freeText
            draft.name = name
            draft.layerID = layerID
            draft.page = page
            draft.contents = mark.content
            draft.fontSize = mark.size
            draft.fontFamily = mark.fontFamily
            draft.colour = [colour.red, colour.green, colour.blue]
            return draft
        case .stamp:
            let stamp = StampLibrary.stamp(id: mark.content)
            var draft: PDFAnnotationDraft?
            if case .music(let glyph) = stamp.artwork {
                draft = glyphPathDraft(StampGeometry.path(for: glyph, centre: centre, box: mark.size), colour: colour)
            }
            guard var draft = draft ?? rasterDraft(mark, colour: colour) else { return nil }
            draft.subtype = .stamp
            draft.name = name
            draft.layerID = layerID
            draft.page = page
            draft.contents = stamp.title
            draft.stampName = "Volti" + stamp.id.split(separator: ".").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            draft.colour = [colour.red, colour.green, colour.blue]
            return draft
        }
    }

    private static func glyphPathDraft(_ path: CGPath, colour: RGBA) -> PDFAnnotationDraft {
        let content = "\(rgb(colour)) rg\n\(operators(path)) f"
        return draft(content: content, bounds: path.boundingBoxOfPath.insetBy(dx: -2, dy: -2), opacity: colour.alpha)
    }

    /// Outline the same visual lines as the editor while keeping the unwrapped
    /// content in the editable FreeText dictionary.
    private static func glyphDraft(_ lines: [AnnotationTextLayout.Line], font: UIFont, colour: RGBA) -> PDFAnnotationDraft? {
        let path = CGMutablePath()
        for line in lines where !line.text.isEmpty {
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [.font: font]))
            for run in CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? [] {
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let runFont = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? (font as CTFont)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                for (glyph, position) in zip(glyphs, positions) {
                    var placement = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: line.baseline.x + position.x, ty: line.baseline.y - position.y)
                    if let outline = CTFontCreatePathForGlyph(runFont, glyph, &placement) {
                        path.addPath(outline)
                    } else if !isBlank(runFont, glyph) {
                        return nil
                    }
                }
            }
        }
        guard !path.isEmpty else { return nil }
        return glyphPathDraft(path, colour: colour)
    }

    private static func isBlank(_ font: CTFont, _ glyph: CGGlyph) -> Bool {
        var glyph = glyph
        var rect = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, &rect, 1)
        return rect.isEmpty
    }

    /// SF Symbols and colour glyphs have no outlines: they are drawn into a bitmap at four times page resolution.
    private static func rasterDraft(_ mark: AnnotationMark, colour: RGBA) -> PDFAnnotationDraft? {
        let bounds = AnnotationRenderer.markBounds(mark).insetBy(dx: -4, dy: -4).integral
        let format = UIGraphicsImageRendererFormat()
        format.scale = 4
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            context.cgContext.translateBy(x: -bounds.minX, y: -bounds.minY)
            AnnotationRenderer.draw(mark, transform: .identity)
        }
        guard let cgImage = image.cgImage, let encoded = try? AnnotationImageEncoder.encode(cgImage) else { return nil }
        let scale = bounds.width / CGFloat(cgImage.width)
        let placed = CGRect(
            x: bounds.minX + CGFloat(encoded.crop.minX) * scale, y: bounds.minY + CGFloat(encoded.crop.minY) * scale,
            width: CGFloat(encoded.crop.width) * scale, height: CGFloat(encoded.crop.height) * scale)
        return imageDraft(encoded.image, in: placed)
    }

    // MARK: Raster layers

    static func imageDraft(_ image: PDFImageDraft, in rect: CGRect) -> PDFAnnotationDraft {
        let content = "q \(format(rect.width)) 0 0 \(format(-rect.height)) \(format(rect.minX)) \(format(rect.maxY)) cm /Im0 Do Q"
        var result = draft(content: content, bounds: rect, opacity: 1)
        result.appearance.images = ["Im0": image]
        result.subtype = .stamp
        return result
    }

    private static func draft(content: String, bounds: CGRect, opacity: Double) -> PDFAnnotationDraft {
        PDFAnnotationDraft(
            subtype: .stamp, name: "", layerID: 0, page: 0, bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: min(1, opacity)))
    }

    // MARK: Content stream helpers

    static func format(_ value: CGFloat) -> String { PDFSerializer.format((Double(value) * 1000).rounded() / 1000) }

    private static func point(_ point: CGPoint) -> String { "\(format(point.x)) \(format(point.y))" }

    private static func rgb(_ colour: RGBA) -> String {
        [colour.red, colour.green, colour.blue].map { PDFSerializer.format(($0 * 1000).rounded() / 1000) }.joined(separator: " ")
    }

    static func operators(_ path: CGPath) -> String {
        var parts: [String] = []
        var current = CGPoint.zero
        var start = CGPoint.zero
        path.applyWithBlock { element in
            let element = element.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint:
                current = points[0]
                start = current
                parts.append("\(point(current)) m")
            case .addLineToPoint:
                current = points[0]
                parts.append("\(point(current)) l")
            case .addQuadCurveToPoint:
                let control = points[0], end = points[1]
                let first = CGPoint(x: current.x + 2 / 3 * (control.x - current.x), y: current.y + 2 / 3 * (control.y - current.y))
                let second = CGPoint(x: end.x + 2 / 3 * (control.x - end.x), y: end.y + 2 / 3 * (control.y - end.y))
                current = end
                parts.append("\(point(first)) \(point(second)) \(point(end)) c")
            case .addCurveToPoint:
                current = points[2]
                parts.append("\(point(points[0])) \(point(points[1])) \(point(points[2])) c")
            case .closeSubpath:
                current = start
                parts.append("h")
            @unknown default:
                break
            }
        }
        return parts.joined(separator: "\n")
    }
}

/// Splits a raster layer into compressible RGB and alpha planes, cropped to its visible pixels.
enum AnnotationImageEncoder {
    struct Encoded {
        var image: PDFImageDraft
        /// The kept pixel rect, top-left origin.
        var crop: CGRect
    }

    /// A nil result represents a fully transparent layer. Encoding failures
    /// must abort export so the user never gets an incomplete score.
    static func encode(_ image: CGImage) throws -> Encoded? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data
        else { throw PDFError("Could not allocate the annotation image.") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let words = UnsafeRawPointer(data).bindMemory(to: UInt32.self, capacity: width * height)
        let zeros = [UInt8](repeating: 0, count: width * 4)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height where memcmp(pixels + y * width * 4, zeros, width * 4) != 0 {
            let row = words + y * width
            minY = min(minY, y)
            maxY = y
            var left = 0
            while left < min(minX, width), row[left] == 0 { left += 1 }
            minX = min(minX, left)
            var right = width - 1
            while right > maxX, row[right] == 0 { right -= 1 }
            maxX = max(maxX, right)
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let cropWidth = maxX - minX + 1, cropHeight = maxY - minY + 1
        var rgb = Data(count: cropWidth * cropHeight * 3)
        var alpha = Data(count: cropWidth * cropHeight)
        var isOpaque = true
        rgb.withUnsafeMutableBytes { rgbBuffer in
            alpha.withUnsafeMutableBytes { alphaBuffer in
                let rgbOut = rgbBuffer.bindMemory(to: UInt8.self).baseAddress!
                let alphaOut = alphaBuffer.bindMemory(to: UInt8.self).baseAddress!
                for y in 0..<cropHeight {
                    let row = pixels + ((minY + y) * width + minX) * 4
                    for x in 0..<cropWidth {
                        let a = Int(row[x * 4 + 3])
                        let index = y * cropWidth + x
                        alphaOut[index] = UInt8(a)
                        if a != 255 { isOpaque = false }
                        guard a > 0 else { continue }
                        for channel in 0..<3 {
                            rgbOut[index * 3 + channel] = UInt8(min(255, (Int(row[x * 4 + channel]) * 255 + a / 2) / a))
                        }
                    }
                }
            }
        }
        return Encoded(
            image: PDFImageDraft(width: cropWidth, height: cropHeight, rgb: rgb, alpha: isOpaque ? nil : alpha),
            crop: CGRect(x: minX, y: minY, width: cropWidth, height: cropHeight))
    }
}
