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

    static func ink(_ stroke: PKStroke, layerID: Int64, page: Int, index: Int) -> PDFAnnotationDraft? {
        let path = stroke.path
        guard !path.isEmpty else { return nil }
        let transform = stroke.transform
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        guard scale.isFinite, scale > 0 else { return nil }
        let full = CGFloat.zero...CGFloat(path.count - 1)
        // PencilKit reports centreline ranges. When only a nib edge remains,
        // its exact AP still needs the original path clipped by the mask.
        let mask = stroke.mask
        let ranges = mask == nil ? [full] : stroke.maskedPathRanges
        let colour = RGBA(stroke.ink.color)
        var content = "\(rgb(colour)) RG 1 J 1 j\n"
        var edgeMask: CGPath?
        if let mask {
            var matrix = transform
            guard let clip = mask.cgPath.copy(using: &matrix), !clip.isEmpty else { return nil }
            if ranges.isEmpty {
                edgeMask = clip.normalized(using: mask.usesEvenOddFillRule ? .evenOdd : .winding)
            }
            content += operators(clip) + (mask.usesEvenOddFillRule ? "\nW* n\n" : "\nW n\n")
        }

        var spans: [(range: ClosedRange<CGFloat>, samples: [InkSample])] = []
        var widthSum: CGFloat = 0
        var count = 0
        var bounds = CGRect.null
        let drawingRanges = edgeMask == nil ? ranges : [full]
        for range in drawingRanges where range.overlaps(full) {
            let visible = range.clamped(to: full)
            let samples = inkSamples(stroke, in: visible, transform: transform, scale: scale, edgeOnly: edgeMask != nil)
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
        guard count > 0 else { return nil }

        // PDF editors regenerate the appearance using one width and round caps.
        // Each erased gap must also exist in InkList, independently of the AP clip.
        let width: CGFloat
        let paths: [(points: [CGPoint], width: CGFloat)]
        if let edgeMask {
            guard let edge = inkEdge(spans[0].samples, in: edgeMask) else { return nil }
            bounds = bounds.intersection(edgeMask.boundingBoxOfPath)
            guard !bounds.isEmpty else { return nil }
            width = edge.width
            paths = edge.paths.map {
                PDFAnnotationDraft.editablePath($0, trimStart: true, trimEnd: true, width: width)
            }
        } else {
            width = widthSum / CGFloat(count)
            paths = spans.map { span in
                PDFAnnotationDraft.editablePath(span.samples.map(\.location),
                                                trimStart: span.range.lowerBound > 0,
                                                trimEnd: span.range.upperBound < full.upperBound, width: width)
            }
        }
        // All subpaths in an InkList share one border. A short tail must
        // not thin a longer surviving stroke during a colour edit.
        let editableWidth = paths.lazy.map { $0.width }.max() ?? width
        let marker = stroke.ink.inkType == .marker || stroke.ink.inkType == .monoline
        return PDFAnnotationDraft(
            subtype: .ink, name: name(layerID: layerID, page: page, kind: "ink:\(index)"), layerID: layerID, page: page,
            bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: min(1, colour.alpha), multiply: marker),
            colour: [colour.red, colour.green, colour.blue], inkList: paths.map { $0.points }, lineWidth: Double(editableWidth))
    }

    private static func inkEdge(_ samples: [InkSample], in mask: CGPath) -> PDFInkEdge? {
        func clipped(_ points: [CGPoint]) -> [[CGPoint]] {
            let line = CGMutablePath()
            line.addLines(between: points)
            var parts: [[CGPoint]] = []
            var part: [CGPoint] = []
            line.lineIntersection(mask).applyWithBlock { element in
                switch element.pointee.type {
                case .moveToPoint:
                    if part.count > 1 { parts.append(part) }
                    part = [element.pointee.points[0]]
                case .addLineToPoint:
                    part.append(element.pointee.points[0])
                default: break
                }
            }
            if part.count > 1 { parts.append(part) }
            return parts
        }
        guard let edge = PDFInkEdge.project(samples, bounds: mask.boundingBoxOfPath, intersect: { a, b in
            clipped([a, b]).map { ($0[0], $0[$0.count - 1]) }
        }) else { return nil }
        // Re-clip the projected centres so gaps narrower than the sample
        // interval still split InkList instead of being bridged on an edit.
        let paths = edge.paths.flatMap { $0.count == 1 ? [$0] : clipped($0) }
        return paths.isEmpty ? nil : PDFInkEdge(paths: paths, width: edge.width)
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
            guard var draft = glyphDraft(layout, font: mark.font, colour: colour)
                    ?? rasterDraft(mark, colour: colour) else { return nil }
            draft.bounds = draft.bounds.union(layout.box)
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
    private static func glyphDraft(_ layout: AnnotationTextLayout, font: UIFont, colour: RGBA) -> PDFAnnotationDraft? {
        let path = CGMutablePath()
        for line in layout.lines where !line.text.isEmpty {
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
