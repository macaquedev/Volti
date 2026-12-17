import Foundation

/// An annotation to write, in Volti page space (`AnnotationSpace.width` wide, y down).
struct PDFAnnotationDraft: Sendable {
    enum Subtype: String, Sendable {
        case ink = "Ink"
        case freeText = "FreeText"
        case stamp = "Stamp"
        case square = "Square"
        case circle = "Circle"
    }

    var subtype: Subtype
    var name: String
    var layerID: Int64
    var page: Int
    var bounds: CGRect
    var appearance: PDFAppearanceDraft
    var contents: String?
    var colour: [Double]?
    var inkList: [[CGPoint]] = []
    var lineWidth: Double?
    var inkBands: PDFInkEdge.RectangularBands?
    var fontSize: Double?
    var fontFamily: String?
    var textBounds: CGRect?
    var stampName: String?
    var clockwiseRotation = 0

    /// MuPDF regenerates FreeText at 0.8 em from the top and 1.2 em
    /// between baselines. Center that run on the actual TextKit baselines
    /// so a different line spacing moves both ends as little as possible.
    static func editableTextBounds(
        _ area: CGRect, within bounds: CGRect, baselines: [CGFloat], fontSize: Double
    ) -> CGRect {
        guard let first = baselines.first, let last = baselines.last else { return area }
        let em = CGFloat(fontSize)
        let leading = 1.2 * em
        let span = CGFloat(baselines.count - 1) * leading
        let top = (first + last - span) / 2 - 0.8 * em
        // Long notes can outgrow the editor's vertical padding at 1.2 em.
        // Keep the fitted area inside the artwork so /RD retains the wrap width.
        let height = min(bounds.height, max(area.height, span + leading))
        let y = max(bounds.minY, min(top, bounds.maxY - height))
        return CGRect(x: area.minX, y: y, width: area.width, height: height)
    }

    /// ISO 32000-1 table 174 orders /RD as left, top, right, bottom.
    /// Some editors swap top and bottom. Use symmetric margins in PDF
    /// coordinates, expanding only the transparent frame, never the artwork.
    func textFrame(in geometry: PDFPageGeometry) -> (bounds: CGRect, margins: PDFValue)? {
        guard subtype == .freeText, let inner = textBounds, !inner.isEmpty, bounds.contains(inner) else { return nil }
        let x = max(inner.minX - bounds.minX, bounds.maxX - inner.maxX)
        let y = max(inner.minY - bounds.minY, bounds.maxY - inner.maxY)
        let expanded = inner.insetBy(dx: -x, dy: -y)
        // Near the paper edge, keep the original box and share its spare room.
        let frame = geometry.box.contains(geometry.user(expanded)) ? expanded : bounds
        let rect = geometry.user(frame), text = geometry.user(inner)
        let dx = (rect.width - text.width) / 2, dy = (rect.height - text.height) / 2
        // /Rect and the two margins are each rounded to 0.001 pt. Keep
        // enough space that their serialized difference is strictly positive.
        guard dx.isFinite, dy.isFinite, dx >= 0, dy >= 0, max(dx, dy) > 0,
              text.width > 0.002, text.height > 0.002 else { return nil }
        return (frame, .array([dx, dy, dx, dy].map { .rounded(.number($0)) }))
    }

    static func editablePath(
        _ points: [CGPoint], trimStart: Bool, trimEnd: Bool, width: CGFloat
    ) -> (points: [CGPoint], width: CGFloat) {
        guard let first = points.first, let last = points.last else { return ([], width) }
        let radius = width / 2
        var start = 0, end = points.count - 1
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        // A mask intersection can leave one long segment with a few short
        // segments at the other end. Find where each round cap fits inside
        // the cut, interpolating on the segment that crosses its radius.
        var points = points
        func trim(from index: Int, towards limit: Int, step: Int) -> Int {
            let origin = points[index]
            var i = index
            while i != limit {
                let next = points[i + step]
                let length = distance(origin, next)
                if length > radius {
                    let here = points[i]
                    let dx = next.x - here.x, dy = next.y - here.y
                    let x = here.x - origin.x, y = here.y - origin.y
                    let a = dx * dx + dy * dy
                    let b = dx * x + dy * y
                    let c = x * x + y * y - radius * radius
                    let t = (sqrt(max(0, b * b - a * c)) - b) / a
                    points[i] = CGPoint(x: here.x + t * dx, y: here.y + t * dy)
                    return i
                }
                i += step
                if length == radius { break }
            }
            return i
        }
        if trimStart { start = trim(from: start, towards: end, step: 1) }
        if trimEnd { end = trim(from: end, towards: start, step: -1) }
        if start == end {
            // Some editors drop one-vertex curves. A tiny distinct second
            // vertex also survives the writer's rounding to PDF units.
            // A clipped fragment shorter than its round caps must also
            // narrow on regeneration. Anchor at the uncut tip or midway
            // between two cuts. Leave genuine single-point dots full size.
            let length = distance(first, last)
            let dot: CGPoint
            var diameter = width
            if length > 0, trimStart && trimEnd {
                dot = CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2)
                diameter = min(width, length)
            } else {
                dot = trimStart ? last : first
                if length > 0 { diameter = min(width, 2 * length) }
            }
            return ([dot, CGPoint(x: dot.x + 0.01, y: dot.y)], diameter)
        }

        // Discard redundant samples on straight runs without joining spans.
        // Keep sharp turns, including a reversal back along the same line.
        var result = [points[start]]
        var anchor = points[start]
        var errorBound: CGFloat = 0
        for i in (start + 1)..<end {
            let here = points[i], next = points[i + 1]
            let dx = next.x - anchor.x, dy = next.y - anchor.y
            let x = here.x - anchor.x, y = here.y - anchor.y
            let projection = dx * x + dy * y
            // Replacing anchor…here with anchor…next moves any point on
            // the previous segment by at most the distance of here to the
            // new segment. Carry that bound across all discarded samples.
            if projection > 0, projection < dx * dx + dy * dy {
                errorBound += abs(dx * y - dy * x) / hypot(dx, dy)
                if errorBound <= 0.05 { continue }
            }
            result.append(here)
            anchor = here
            errorBound = 0
        }
        result.append(points[end])
        return (result, width)
    }
}

/// A content stream in page space. With `opacity` below 1 or `multiply`, it is painted as a
/// transparency group so overlapping parts do not darken each other.
struct PDFAppearanceDraft: Sendable {
    var content: Data
    var images: [String: PDFImageDraft] = [:]
    var opacity: Double = 1
    var multiply = false
}

/// 8-bit RGB samples with an optional 8-bit soft mask, row by row from the top.
struct PDFImageDraft: Hashable, Sendable {
    var width: Int
    var height: Int
    var rgb: Data
    var alpha: Data?
}

struct PDFLayerDraft: Sendable {
    var id: Int64
    var name: String
    var isVisible: Bool
}

struct PDFMetadataDraft: Sendable {
    var title: String
    var author: String?
    var keywords: String?
    var pageLabels: PDFValue?
}

extension PageNumbering {
    /// A PDF number tree. Each entry begins at a zero-based physical page.
    func pdfLabels(in pages: Range<Int>) -> PDFValue {
        var ranges: [PDFValue] = []
        if pages.lowerBound < frontMatterCount {
            var roman = PDFDictionary(["S": .name("r")])
            if pages.lowerBound > 0 { roman["St"] = .integer(pages.lowerBound + 1) }
            ranges += [.integer(0), .dictionary(roman)]
        }
        let firstDecimal = max(pages.lowerBound, frontMatterCount)
        if firstDecimal < pages.upperBound {
            let decimal = PDFDictionary(["S": .name("D"), "St": .integer(first + firstDecimal)])
            ranges += [.integer(firstDecimal - pages.lowerBound), .dictionary(decimal)]
        }
        return .dictionary(PDFDictionary(["Nums": .array(ranges)]))
    }
}

struct PDFAnnotationExport: Sendable {
    var layers: [PDFLayerDraft] = []
    var annotations: [PDFAnnotationDraft] = []
    var metadata: PDFMetadataDraft?
    var aspect: PDFExportAspect?
    var fixedSizePages = IndexSet()
}

enum PDFAnnotationWriter {
    static let namePrefix = "volti:"
    static let layerKey = "VoltiLayer"
    static let markerKey = "VoltiAnnotations"

    /// Only add to the source document. Its existing annotations and optional content
    /// belong to the source, even when a different Volti library created them.
    static func update(
        for file: PDFFile, export: PDFAnnotationExport, date: Date = Date(), compress: (Data) -> Data?
    ) throws -> Data {
        if let problem = file.encryptionProblem { throw PDFError(problem) }
        guard let catalogReference = file.catalogReference else { throw PDFError("no catalog") }
        let pages = try file.pages()
        var update = PDFUpdate(file: file)
        let dateValue = PDFValue.text(pdfDate(date))

        let usedLayers = Set(export.annotations.map(\.layerID))
        var layerReferences: [Int64: PDFReference] = [:]
        var layerNames: [Int64: String] = [:]
        for layer in export.layers where usedLayers.contains(layer.id) {
            layerNames[layer.id] = layer.name
            layerReferences[layer.id] = update.add(.dictionary(PDFDictionary([
                "Type": .name("OCG"), "Name": .text(layer.name), layerKey: .integer(Int(layer.id)),
            ])))
        }

        let draftsByPage = Dictionary(grouping: export.annotations, by: \.page)
        guard draftsByPage.keys.allSatisfy(pages.indices.contains) else {
            throw PDFError("an annotation refers to a page outside the exported range")
        }
        // Repeated stamps and repeated setlist pages may share immutable pixels.
        // Keep the cache local to this update. Each mark owns its form and layer.
        var imageReferences: [PDFImageDraft: PDFReference] = [:]
        // A local link may target a later page with a different placement.
        var layouts: [PDFReference: PDFExportLayout] = [:]
        if let aspect = export.aspect {
            for (index, page) in pages.enumerated() where !export.fixedSizePages.contains(index) {
                layouts[page.reference] = try PDFExportLayout(page: page.geometry, aspect: aspect)
            }
        }
        for (index, source) in pages.enumerated() {
            let drafts = draftsByPage[index] ?? []
            let layout = layouts[source.reference]
            guard !drafts.isEmpty || layout != nil else { continue }
            let page: PDFPageEntry
            if let layout {
                page = layout.place(source, in: file, layouts: layouts, update: &update)
            } else {
                page = source
            }
            var annotations = file.resolve(page.dictionary["Annots"]).array ?? []
            var names = Set(annotations.compactMap { file.resolve(file.resolve($0).dictionary?["NM"]).text })
            for var draft in drafts {
                if !names.insert(draft.name).inserted {
                    draft.name += ":" + UUID().uuidString
                    names.insert(draft.name)
                }
                let reference = add(
                    draft, page: page, layer: layerReferences[draft.layerID], layerName: layerNames[draft.layerID],
                    date: dateValue, to: &update, imageReferences: &imageReferences, compress: compress)
                annotations.append(.reference(reference))
            }
            var dictionary = page.dictionary
            if !annotations.isEmpty { dictionary["Annots"] = .array(annotations) }
            update.replace(page.reference, with: .dictionary(dictionary))
        }

        var catalog = file.catalog
        if let labels = export.metadata?.pageLabels { catalog["PageLabels"] = labels }
        if !layerReferences.isEmpty {
            catalog["OCProperties"] = optionalContent(file: file, layers: export.layers, references: layerReferences)
        }
        let previousCount = max(0, catalog[markerKey]?.integer ?? 0)
        catalog[markerKey] = .integer(min(previousCount, Int.max - export.annotations.count) + export.annotations.count)
        if file.version < 1.5 { catalog["Version"] = .name("1.5") }
        update.replace(catalogReference, with: .dictionary(catalog))

        var trailer = PDFDictionary()
        if let metadata = export.metadata {
            var info = file.info
            info["Title"] = .text(metadata.title)
            info["Author"] = metadata.author.map(PDFValue.text)
            info["Keywords"] = metadata.keywords.map(PDFValue.text)
            info["ModDate"] = dateValue
            if let reference = file.trailer["Info"]?.reference {
                update.replace(reference, with: .dictionary(info))
            } else {
                trailer["Info"] = .reference(update.add(.dictionary(info)))
            }
        }
        return update.serialized(file: file, baseLength: file.bytes.count, trailer: trailer)
    }

    private static func add(
        _ draft: PDFAnnotationDraft, page: PDFPageEntry, layer: PDFReference?, layerName: String?, date: PDFValue,
        to update: inout PDFUpdate, imageReferences: inout [PDFImageDraft: PDFReference], compress: (Data) -> Data?
    ) -> PDFReference {
        let geometry = page.geometry
        let scale = geometry.scale
        let textFrame = draft.textFrame(in: geometry)
        let bounds = textFrame?.bounds ?? draft.bounds
        let rect = geometry.user(bounds)
        var annotation = PDFDictionary([
            "Type": .name("Annot"), "Subtype": .name(draft.subtype.rawValue), "Rect": .rect(rect),
            "P": .reference(page.reference), "NM": .text(draft.name), "F": .integer(4), "M": date,
        ])
        if let layer { annotation["OC"] = .reference(layer) }
        if let layerName { annotation["T"] = .text(layerName) }
        if let contents = draft.contents { annotation["Contents"] = .text(contents) }
        // In FreeText, /C is the background. Its foreground belongs in /DA only.
        if let colour = draft.colour, draft.subtype != .freeText {
            let interior = draft.subtype == .square || draft.subtype == .circle
            annotation[interior ? "IC" : "C"] = .array(colour.map { .rounded(.real($0)) })
        }
        if draft.appearance.opacity < 1 { annotation["CA"] = .rounded(.real(draft.appearance.opacity)) }
        if draft.appearance.multiply { annotation["BM"] = .name("Multiply") }
        switch draft.subtype {
        case .ink:
            let packed = draft.inkBands?.packed(forScale: scale)
            let paths = packed?.paths ?? draft.inkList
            annotation["InkList"] = .array(paths.map { points in
                .array(points.flatMap { point -> [PDFValue] in
                    let user = geometry.user(point)
                    return [.rounded(.real(user.x)), .rounded(.real(user.y))]
                })
            })
            if let width = packed.map({ Double($0.width) }) ?? draft.lineWidth {
                // Okular edits /Border. An existing /BS takes precedence over those edits
                // on reopen, so use one width that both Okular and MuPDF can update.
                annotation["Border"] = .array([.integer(0), .integer(0), .rounded(.real(width * scale))])
            }
        case .freeText:
            let colour = (draft.colour ?? [0, 0, 0]).map { PDFSerializer.format($0) }.joined(separator: " ")
            let size = PDFSerializer.format(((draft.fontSize ?? 12) * scale * 100).rounded() / 100)
            // AP preserves the exact face. Editors regenerate text using a
            // standard PDF font, so retain Courier and Times when available.
            let font = switch draft.fontFamily {
            case "Courier", "Courier New": "Cour"
            case "Times", "Times New Roman": "TiRo"
            default: "Helv"
            }
            annotation["DA"] = .text("\(colour) rg /\(font) \(size) Tf")
            // Editors rebuild FreeText in unrotated user space. Counteract
            // the page turn even for horizontal text written after rotation.
            let rotation = (geometry.rotation - draft.clockwiseRotation + 360) % 360
            if rotation != 0 { annotation["Rotate"] = .integer(rotation) }
            annotation["RD"] = textFrame?.margins
            annotation["Q"] = .integer(0)
            annotation["BS"] = .dictionary(PDFDictionary(["W": .integer(0)]))
        case .square, .circle:
            // The filled contour reaches the exact bounds, without a default outline.
            annotation["Border"] = .array([.integer(0), .integer(0), .integer(0)])
        case .stamp:
            if let name = draft.stampName { annotation["Name"] = .name(name) }
        }
        annotation["AP"] = .dictionary(PDFDictionary([
            "N": .reference(appearance(draft.appearance, bounds: bounds, geometry: geometry,
                                      to: &update, imageReferences: &imageReferences, compress: compress)),
        ]))
        return update.add(.dictionary(annotation))
    }

    private static func appearance(
        _ draft: PDFAppearanceDraft, bounds: CGRect, geometry: PDFPageGeometry, to update: inout PDFUpdate,
        imageReferences: inout [PDFImageDraft: PDFReference], compress: (Data) -> Data?
    ) -> PDFReference {
        var images = PDFDictionary()
        for (name, image) in draft.images.sorted(by: { $0.key < $1.key }) {
            if let reference = imageReferences[image] {
                images[name] = .reference(reference)
            } else {
                let reference = add(image, to: &update, compress: compress)
                imageReferences[image] = reference
                images[name] = .reference(reference)
            }
        }
        let toUser = PDFSerializer.matrix(geometry.matrix)
        var resources = PDFDictionary()
        var content: Data
        if draft.opacity < 1 || draft.multiply {
            var inner = PDFDictionary()
            if !images.keys.isEmpty { inner["XObject"] = .dictionary(images) }
            let group = PDFDictionary([
                "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(bounds),
                "Group": .dictionary(PDFDictionary(["Type": .name("Group"), "S": .name("Transparency")])),
                "Resources": .dictionary(inner),
            ])
            let form = addContent(group, content: draft.content, to: &update, compress: compress)
            resources["ExtGState"] = .dictionary(PDFDictionary([
                "GS0": .dictionary(PDFDictionary([
                    "Type": .name("ExtGState"), "CA": .rounded(.real(draft.opacity)), "ca": .rounded(.real(draft.opacity)),
                    "BM": .name(draft.multiply ? "Multiply" : "Normal"),
                ])),
            ]))
            resources["XObject"] = .dictionary(PDFDictionary(["Fm0": .reference(form)]))
            content = Data("q \(toUser) cm /GS0 gs /Fm0 Do Q".utf8)
        } else {
            if !images.keys.isEmpty { resources["XObject"] = .dictionary(images) }
            content = Data("q \(toUser) cm\n".utf8)
            content.append(draft.content)
            content.append(contentsOf: Array("\nQ".utf8))
        }
        let dictionary = PDFDictionary([
            "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": .rect(geometry.user(bounds)),
            "Resources": .dictionary(resources),
        ])
        return addContent(dictionary, content: content, to: &update, compress: compress)
    }

    private static func addContent(_ dictionary: PDFDictionary, content: Data, to update: inout PDFUpdate, compress: (Data) -> Data?) -> PDFReference {
        var dictionary = dictionary
        if content.count > 256, let compressed = compress(content), compressed.count < content.count {
            dictionary["Filter"] = .name("FlateDecode")
            return update.addStream(dictionary, data: compressed)
        }
        return update.addStream(dictionary, data: content)
    }

    private static func add(_ image: PDFImageDraft, to update: inout PDFUpdate, compress: (Data) -> Data?) -> PDFReference {
        func samples(_ data: Data, colours: Int) -> (data: Data, filter: PDFDictionary) {
            var dictionary = PDFDictionary([
                "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .integer(image.width),
                "Height": .integer(image.height), "ColorSpace": .name(colours == 3 ? "DeviceRGB" : "DeviceGray"),
                "BitsPerComponent": .integer(8),
            ])
            let filtered = PDFPredictor.encodeUp(data, rowLength: image.width * colours)
            if let compressed = compress(filtered), compressed.count < data.count {
                dictionary["Filter"] = .name("FlateDecode")
                dictionary["DecodeParms"] = .dictionary(PDFDictionary([
                    "Predictor": .integer(12), "Colors": .integer(colours), "Columns": .integer(image.width),
                    "BitsPerComponent": .integer(8),
                ]))
                return (compressed, dictionary)
            }
            return (data, dictionary)
        }
        var colour = samples(image.rgb, colours: 3)
        if let alpha = image.alpha {
            let mask = samples(alpha, colours: 1)
            colour.filter["SMask"] = .reference(update.addStream(mask.filter, data: mask.data))
        }
        return update.addStream(colour.filter, data: colour.data)
    }

    private static func optionalContent(file: PDFFile, layers: [PDFLayerDraft], references: [Int64: PDFReference]) -> PDFValue {
        var (properties, defaults, on, off) = file.optionalContent
        let previous = file.resolve(properties["OCGs"]).array ?? []
        let added = layers.compactMap { layer in references[layer.id].map { (layer, $0) } }
        let groups = previous + added.map { .reference($0.1) }
        properties["OCGs"] = .array(groups)
        for (layer, reference) in added {
            if layer.isVisible { on.append(.reference(reference)) } else { off.append(.reference(reference)) }
        }
        defaults["ON"] = on.isEmpty ? nil : .array(on)
        defaults["OFF"] = off.isEmpty ? nil : .array(off)
        var order = file.resolve(defaults["Order"]).array ?? []
        if !added.isEmpty { order.append(.array([.text("Volti")] + added.map { .reference($0.1) })) }
        defaults["Order"] = order.isEmpty ? nil : .array(order)
        if defaults["Name"] == nil { defaults["Name"] = .text("Default") }
        properties["D"] = .dictionary(defaults)
        return .dictionary(properties)
    }

    static func pdfDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return "D:\(formatter.string(from: date))Z"
    }
}
