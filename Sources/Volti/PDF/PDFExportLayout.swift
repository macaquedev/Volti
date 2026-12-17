import Foundation

enum PDFExportAspect: String, CaseIterable, Sendable {
    case standard = "Standard"
    case original = "Original"
}

/// One uniform transformation for the original content, its embedded annotations
/// and the new overlay. Keeping /Rotate avoids rotating existing appearances twice.
struct PDFExportLayout {
    let sheet: CGRect
    let drawing: PDFPageGeometry
    private let scale: Double
    private let dx: Double
    private let dy: Double

    init(page: PDFPageGeometry, aspect: PDFExportAspect) throws {
        let source = page.displayedSize
        guard source.width > 0, source.height > 0, source.width.isFinite, source.height.isFinite else {
            throw PDFError("Invalid page size.")
        }
        let landscape = aspect == .standard && source.width > source.height
        let standard = AnnotationSpace.sheet
        let factor = landscape ? standard.height / source.width : min(standard.width / source.width, standard.height / source.height)
        let width = source.width * factor
        let height = source.height * factor
        let size: CGSize
        switch aspect {
        case .standard:
            size = landscape ? CGSize(width: standard.height, height: standard.width) : standard
        case .original:
            size = CGSize(width: max(1, width.rounded()), height: max(1, height.rounded()))
        }
        let paper = CGRect(origin: .zero, size: page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width))
        let sheetGeometry = PDFPageGeometry(mediaBox: paper, cropBox: nil, rotation: page.rotation)
        // Center horizontally, but keep a short page flush with the top of the paper.
        let inset = ((size.width - width) / 2).rounded()
        let origin = sheetGeometry.user(CGPoint(x: inset / sheetGeometry.scale, y: 0))
        let oldOrigin = page.user(CGPoint.zero)
        let tx = origin.x - oldOrigin.x * factor
        let ty = origin.y - oldOrigin.y * factor
        let placed = CGRect(x: page.box.minX * factor + tx, y: page.box.minY * factor + ty,
                            width: page.box.width * factor, height: page.box.height * factor)
        sheet = paper
        drawing = PDFPageGeometry(mediaBox: placed, cropBox: nil, rotation: page.rotation)
        scale = factor
        dx = tx
        dy = ty
    }

    /// Wrap the existing content streams without decoding or rasterizing any of them.
    func place(_ page: PDFPageEntry, in file: PDFFile, layouts: [PDFReference: PDFExportLayout],
               update: inout PDFUpdate) -> PDFPageEntry {
        var dictionary = page.dictionary
        dictionary["MediaBox"] = .rect(sheet)
        dictionary["CropBox"] = .rect(sheet)
        for key in ["BleedBox", "TrimBox", "ArtBox", "UserUnit"] { dictionary[key] = nil }
        let box = page.geometry.box
        if let content = dictionary["Contents"], content != .null {
            let streams = file.resolve(content).array ?? [content]
            let cm = PDFSerializer.matrix([scale, 0, 0, scale, dx, dy])
            let clip = [box.minX, box.minY, box.width, box.height].map { PDFSerializer.format($0) }.joined(separator: " ")
            let prefix = Data("q \(cm) cm \(clip) re W n\n".utf8)
            let begin = update.addStream(PDFDictionary(), data: prefix)
            let end = update.addStream(PDFDictionary(), data: Data("\nQ\n".utf8))
            dictionary["Contents"] = .array([.reference(begin)] + streams + [.reference(end)])
        }
        if let annotations = file.resolve(dictionary["Annots"]).array {
            dictionary["Annots"] = .array(annotations.map { annotation in
                guard let source = file.resolve(annotation).dictionary else { return annotation }
                var result = placeAnnotation(source, in: file)
                if file.resolve(source["Subtype"]).name == "Link" {
                    Self.placeDestination(in: &result, file: file, layouts: layouts, update: &update)
                }
                guard let reference = annotation.reference else { return .dictionary(result) }
                if result != source { update.replace(reference, with: .dictionary(result)) }
                return annotation
            })
        }
        return PDFPageEntry(reference: page.reference, dictionary: dictionary, geometry: drawing)
    }

    /// Explicit local destination coordinates use the target's default user space.
    /// The content matrix already accounts for the retained page rotation.
    private static func placeDestination(
        in link: inout PDFDictionary, file: PDFFile, layouts: [PDFReference: PDFExportLayout], update: inout PDFUpdate
    ) {
        // The action and its destination may each be shared with other consumers.
        func copy(_ original: PDFValue, replacing value: PDFValue) -> PDFValue {
            original.reference == nil ? value : .reference(update.add(value))
        }
        func placed(_ destination: PDFValue) -> PDFValue? {
            guard var values = file.resolve(destination).array, values.count >= 2,
                  let page = values[0].reference, let target = layouts[page] else { return nil }
            // Never reinterpret a missing reference as an explicit null.
            func operand(_ value: PDFValue) -> PDFValue? {
                guard let ref = value.reference else { return value }
                return try? file.fetch(ref).value
            }
            let coordinates: ClosedRange<Int>
            let kind = file.resolve(values[1]).name
            switch kind {
            case "XYZ" where values.count == 5:
                guard let zoom = operand(values[4]) else { return nil }
                if zoom != .null {
                    guard let value = zoom.double, value.isFinite, value >= 0 else { return nil }
                }
                coordinates = 2...3
            case "FitR" where values.count == 6:
                // Unlike XYZ, FitR requires all four edges of a nonempty rectangle.
                guard let left = operand(values[2])?.double, let bottom = operand(values[3])?.double,
                      let right = operand(values[4])?.double, let top = operand(values[5])?.double,
                      left < right, bottom < top else { return nil }
                coordinates = 2...5
            case "FitH", "FitBH", "FitV", "FitBV":
                guard values.count == 3 else { return nil }
                coordinates = 2...2
            default: return nil
            }
            var changed = false
            for index in coordinates {
                guard let coordinate = operand(values[index]) else { return nil }
                if coordinate == .null { continue }
                guard let number = coordinate.double else { return nil }
                let isX = index.isMultiple(of: 2) && kind != "FitH" && kind != "FitBH"
                let moved = number * target.scale + (isX ? target.dx : target.dy)
                guard moved.isFinite else { return nil }
                if moved != number {
                    values[index] = .number(moved)
                    changed = true
                }
            }
            return changed ? copy(destination, replacing: .array(values)) : nil
        }
        if let destination = link["Dest"] {
            guard link["A"] == nil, let adjusted = placed(destination) else { return }
            link["Dest"] = adjusted
        } else if let original = link["A"], var action = file.resolve(original).dictionary,
                  file.resolve(action["S"]).name == "GoTo", let destination = action["D"],
                  let adjusted = placed(destination) {
            action["D"] = adjusted
            link["A"] = copy(original, replacing: .dictionary(action))
        }
    }

    private func placeAnnotation(_ source: PDFDictionary, in file: PDFFile) -> PDFDictionary {
        guard scale != 1 || dx != 0 || dy != 0 else { return source }
        func convert(_ values: [PDFValue], translate: Bool = true) -> PDFValue {
            .array(values.enumerated().map { index, entry in
                guard let number = file.resolve(entry).double else { return entry }
                let shift = translate ? (index.isMultiple(of: 2) ? dx : dy) : 0
                return .rounded(.number(number * scale + shift))
            })
        }
        var result = source
        for key in ["Rect", "QuadPoints", "Vertices", "L", "CL"] {
            if let points = file.resolve(source[key]).array { result[key] = convert(points) }
        }
        if let lines = file.resolve(source["InkList"]).array {
            result["InkList"] = .array(lines.map { line in
                guard let points = file.resolve(line).array else { return line }
                return convert(points)
            })
        }
        if scale != 1 {
            let subtype = file.resolve(source["Subtype"]).name
            if subtype == "Line" {
                // Leader lengths, extension, gap and caption offset are relative
                // distances. Editors regenerate the appearance from these and L.
                for key in ["LL", "LLE", "LLO"] {
                    if let length = file.resolve(source[key]).double {
                        result[key] = .rounded(.number(length * scale))
                    }
                }
                if let offset = file.resolve(source["CO"]).array { result["CO"] = convert(offset, translate: false) }
            }
            if subtype == "FreeText", let appearance = file.resolve(source["DA"]).stringData,
               let adjusted = scaledTextAppearance(appearance) {
                result["DA"] = .string(adjusted)
            }
            if let margins = file.resolve(source["RD"]).array { result["RD"] = convert(margins, translate: false) }
            // Keep the editable dash lengths in step with the scaled appearance.
            // A legacy Border stores the pattern after its radii and width.
            if var widths = file.resolve(source["Border"]).array {
                if widths.count == 4, let pattern = file.resolve(widths[3]).array {
                    widths[3] = convert(pattern, translate: false)
                }
                result["Border"] = convert(widths, translate: false)
            }
            // Editors regenerate Ink and Line with a one-point default. Keep
            // an explicit Border in charge when the style omits its width.
            let style = file.resolve(source["BS"])
            let defaultWidth = (subtype == "Ink" || subtype == "Line") && file.resolve(source["Border"]) == .null
            if let original = style.dictionary {
                var border = original
                let width = file.resolve(border["W"])
                if let value = width.double {
                    border["W"] = .rounded(.number(value * scale))
                } else if defaultWidth && width == .null {
                    border["W"] = .rounded(.number(scale))
                }
                if let pattern = file.resolve(border["D"]).array {
                    border["D"] = convert(pattern, translate: false)
                }
                if border != original { result["BS"] = .dictionary(border) }
            } else if defaultWidth && (subtype == "Ink" || style == .null) {
                result["Border"] = .array([.integer(0), .integer(0), .rounded(.number(scale))])
            }
        }
        return result
    }

    /// Rect scales the visible AP, but a PDF editor rebuilds the text using
    /// the font size operand of Tf in DA. Leave all other operands untouched.
    private func scaledTextAppearance(_ data: Data) -> Data? {
        var lexer = PDFLexer(bytes: Array(data))
        var result = Data()
        var copied = 0
        while !lexer.atEnd {
            lexer.skipWhitespace()
            guard !lexer.atEnd else { break }
            if !lexer.peekKeyword().isEmpty {
                _ = lexer.keyword()
                continue
            }
            // Skip complete objects, including strings which can contain "Tf".
            guard let value = try? lexer.parseValue() else { return nil }
            guard value.name != nil else { continue }
            lexer.skipWhitespace()
            let start = lexer.position
            guard let size = (try? lexer.parseValue())?.double, size > 0, (size * scale).isFinite else { continue }
            let end = lexer.position
            lexer.skipWhitespace()
            guard lexer.peekKeyword() == "Tf" else { continue }
            result.append(contentsOf: lexer.bytes[copied..<start])
            result.append(contentsOf: PDFSerializer.format(size * scale).utf8)
            copied = end
        }
        guard copied > 0 else { return nil }
        result.append(contentsOf: lexer.bytes[copied...])
        return result
    }
}
