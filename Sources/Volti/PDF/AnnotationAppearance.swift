import CoreText
import PencilKit
import UIKit

/// Builds PDF annotation drafts that draw exactly what `AnnotationRenderer` draws, in page space.
@MainActor
enum AnnotationAppearance {
    static func name(layerID: Int64, page: Int, kind: String) -> String {
        "\(PDFAnnotationWriter.namePrefix)\(layerID):\(page):\(kind)"
    }

    static func fingerprint(_ stroke: PKStroke) -> String {
        let first = stroke.path.first?.location ?? .zero
        return String(format: "ink:%.6f:%d:%.3f:%.3f", stroke.path.creationDate.timeIntervalSinceReferenceDate, stroke.path.count, first.x, first.y)
    }

    // MARK: Ink

    static func ink(_ stroke: PKStroke, layerID: Int64, page: Int, index: Int) -> PDFAnnotationDraft? {
        let transform = stroke.transform
        let widthScale = sqrt(transform.a * transform.a + transform.b * transform.b)
        let samples = stroke.path.interpolatedPoints(by: .distance(0.5)).map { point in
            (location: point.location.applying(transform), width: max(0.1, point.size.width * widthScale))
        }
        guard let first = samples.first else { return nil }
        let colour = RGBA(stroke.ink.color)
        var content = "\(rgb(colour)) RG 1 J 1 j\n"
        var runWidth = first.width
        content += "\(format(runWidth)) w \(point(first.location)) m"
        if samples.count == 1 { content += " \(point(first.location)) l" }
        for (previous, sample) in zip(samples, samples.dropFirst()) {
            let width = (previous.width + sample.width) / 2
            if abs(width - runWidth) > max(0.05, runWidth * 0.04) {
                runWidth = width
                content += " S\n\(format(width)) w \(point(previous.location)) m"
            }
            content += " \(point(sample.location)) l"
        }
        content += " S"
        let maxWidth = samples.map(\.width).max() ?? 1
        let bounds = boundingRect(samples.map(\.location)).insetBy(dx: -maxWidth / 2 - 1, dy: -maxWidth / 2 - 1)
        let isMarker = stroke.ink.inkType == .marker
        let controlPoints = stroke.path.map { $0.location.applying(transform) }
        return PDFAnnotationDraft(
            subtype: .ink, name: name(layerID: layerID, page: page, kind: "ink:\(index)"), layerID: layerID, page: page,
            bounds: bounds,
            appearance: PDFAppearanceDraft(content: Data(content.utf8), opacity: min(1, colour.alpha), multiply: isMarker),
            colour: [colour.red, colour.green, colour.blue],
            inkList: [controlPoints.isEmpty ? [first.location] : controlPoints],
            lineWidth: samples.map(\.width).reduce(0, +) / Double(samples.count))
    }

    // MARK: Marks

    static func mark(_ mark: AnnotationMark, layerID: Int64, page: Int) -> PDFAnnotationDraft? {
        let colour = RGBA(hex: mark.colour)
        let name = name(layerID: layerID, page: page, kind: "mark:\(mark.id ?? 0)")
        let centre = CGPoint(x: mark.x, y: mark.y)
        switch mark.kind {
        case .text:
            let font = UIFont.systemFont(ofSize: mark.size, weight: .medium)
            guard var draft = glyphDraft(mark.content, font: font, centre: centre, colour: colour, multiline: true)
                    ?? rasterDraft(mark, colour: colour) else { return nil }
            draft.subtype = .freeText
            draft.name = name
            draft.layerID = layerID
            draft.page = page
            draft.contents = mark.content
            draft.fontSize = mark.size
            draft.colour = [colour.red, colour.green, colour.blue]
            return draft
        case .stamp:
            let stamp = StampKind(rawValue: mark.content) ?? .halfNote
            var draft: PDFAnnotationDraft?
            if stamp == .halfNote {
                draft = halfNoteDraft(centre: centre, height: mark.size, colour: colour)
            } else if let glyph = stamp.glyph {
                draft = glyphDraft(glyph, font: UIFont.systemFont(ofSize: mark.size), centre: centre, colour: colour, multiline: false)
            }
            guard var draft = draft ?? rasterDraft(mark, colour: colour) else { return nil }
            draft.subtype = .stamp
            draft.name = name
            draft.layerID = layerID
            draft.page = page
            draft.contents = stamp.title
            draft.stampName = "Volti\(stamp.rawValue.prefix(1).uppercased())\(stamp.rawValue.dropFirst())"
            draft.colour = [colour.red, colour.green, colour.blue]
            return draft
        }
    }

    private static func halfNoteDraft(centre: CGPoint, height: CGFloat, colour: RGBA) -> PDFAnnotationDraft {
        let rect = CGRect(x: centre.x - height * 0.34, y: centre.y - height / 2, width: height * 0.68, height: height)
        let path = HalfNoteShape().path(in: rect).cgPath
        let width = max(1, height * 0.07)
        let content = "\(rgb(colour)) RG 1 J 1 j \(format(width)) w\n\(operators(path)) S"
        return draft(content: content, bounds: rect.insetBy(dx: -width, dy: -width), opacity: colour.alpha)
    }

    /// Text as filled glyph outlines, laid out as `NSAttributedString.draw(at:)` lays it out.
    private static func glyphDraft(_ text: String, font: UIFont, centre: CGPoint, colour: RGBA, multiline: Bool) -> PDFAnnotationDraft? {
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let size: CGSize
        if multiline {
            size = attributed.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin], context: nil).size
        } else {
            size = attributed.size()
        }
        let origin = CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2)
        let path = CGMutablePath()
        var baseline = origin.y + font.ascender
        for line in text.components(separatedBy: "\n") {
            let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: font]))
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
                    var placement = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: origin.x + position.x, ty: baseline - position.y)
                    if let outline = CTFontCreatePathForGlyph(runFont, glyph, &placement) {
                        path.addPath(outline)
                    } else if !isBlank(runFont, glyph) {
                        return nil
                    }
                }
            }
            baseline += font.lineHeight
        }
        guard !path.isEmpty else { return nil }
        let content = "\(rgb(colour)) rg\n\(operators(path)) f"
        let bounds = path.boundingBoxOfPath.union(CGRect(origin: origin, size: size)).insetBy(dx: -2, dy: -2)
        return draft(content: content, bounds: bounds, opacity: colour.alpha)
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
        guard let cgImage = image.cgImage, let encoded = AnnotationImageEncoder.encode(cgImage) else { return nil }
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

    private static func boundingRect(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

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

    static func encode(_ image: CGImage) -> Encoded? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data
        else { return nil }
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
