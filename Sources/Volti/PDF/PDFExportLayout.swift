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
    func place(_ page: PDFPageEntry, in file: PDFFile, update: inout PDFUpdate) -> PDFPageEntry {
        var dictionary = page.dictionary
        dictionary["MediaBox"] = .rect(sheet)
        dictionary["CropBox"] = .rect(sheet)
        for key in ["BleedBox", "TrimBox", "ArtBox", "UserUnit"] { dictionary[key] = nil }
        let box = page.geometry.box
        if let content = dictionary["Contents"], content != .null {
            let streams = file.resolve(content).array ?? [content]
            let cm = [scale, 0, 0, scale, dx, dy].map(PDFSerializer.format).joined(separator: " ")
            let clip = [box.minX, box.minY, box.width, box.height].map { PDFSerializer.format($0) }.joined(separator: " ")
            let prefix = Data("q \(cm) cm \(clip) re W n\n".utf8)
            let begin = update.addStream(PDFDictionary(), data: prefix)
            let end = update.addStream(PDFDictionary(), data: Data("\nQ\n".utf8))
            dictionary["Contents"] = .array([.reference(begin)] + streams + [.reference(end)])
        }
        if let annotations = file.resolve(dictionary["Annots"]).array {
            dictionary["Annots"] = .array(annotations.map { annotation in
                guard let source = file.resolve(annotation).dictionary else { return annotation }
                let result = placeAnnotation(source, in: file)
                guard let reference = annotation.reference else { return .dictionary(result) }
                if result != source { update.replace(reference, with: .dictionary(result)) }
                return annotation
            })
        }
        return PDFPageEntry(reference: page.reference, dictionary: dictionary, geometry: drawing)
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
            if file.resolve(source["Subtype"]).name == "FreeText", let appearance = file.resolve(source["DA"]).stringData,
               let adjusted = scaledTextAppearance(appearance) {
                result["DA"] = .string(adjusted)
            }
            for key in ["Border", "RD"] {
                if let widths = file.resolve(source[key]).array { result[key] = convert(widths, translate: false) }
            }
            if var border = file.resolve(source["BS"]).dictionary,
               let width = file.resolve(border["W"]).double {
                border["W"] = .rounded(.number(width * scale))
                result["BS"] = .dictionary(border)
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
