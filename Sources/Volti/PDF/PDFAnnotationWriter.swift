import Foundation

/// An annotation to write, in Volti page space (`AnnotationSpace.width` wide, y down).
struct PDFAnnotationDraft: Sendable {
    enum Subtype: String, Sendable {
        case ink = "Ink"
        case freeText = "FreeText"
        case stamp = "Stamp"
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
    var fontSize: Double?
    var stampName: String?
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
struct PDFImageDraft: Sendable {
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
    var pdfLabels: PDFValue {
        var ranges: [PDFValue] = []
        if frontMatterCount > 0 {
            ranges += [.integer(0), .dictionary(PDFDictionary(["S": .name("r")]))]
        }
        if frontMatterCount < count {
            let decimal = PDFDictionary(["S": .name("D"), "St": .integer(max(1, first))])
            ranges += [.integer(frontMatterCount), .dictionary(decimal)]
        }
        return .dictionary(PDFDictionary(["Nums": .array(ranges)]))
    }
}

struct PDFAnnotationExport: Sendable {
    var layers: [PDFLayerDraft] = []
    var annotations: [PDFAnnotationDraft] = []
    var metadata: PDFMetadataDraft?
}

enum PDFAnnotationWriter {
    static let namePrefix = "volti:"
    static let layerKey = "VoltiLayer"
    static let markerKey = "VoltiAnnotations"

    static func isOurs(_ annotation: PDFDictionary) -> Bool {
        annotation["NM"]?.text?.hasPrefix(namePrefix) ?? false
    }

    struct Result {
        var data: Data
        var annotationCount: Int
        var skippedPages: Int
    }

    /// Builds an incremental update that replaces Volti's annotations, layers and metadata
    /// in `file` (whose bytes are the first `baseLength` bytes of the output) and keeps
    /// everything else, including other apps' annotations.
    static func update(
        for file: PDFFile, export: PDFAnnotationExport, date: Date = Date(), compress: (Data) -> Data?
    ) throws -> Result {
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
        var written = 0
        for (index, page) in pages.enumerated() {
            let drafts = draftsByPage[index] ?? []
            let existing = file.resolve(page.dictionary["Annots"]).array ?? []
            let kept = existing.filter { entry in
                guard let annotation = file.resolve(entry).dictionary else { return true }
                return !isOurs(annotation)
            }
            guard !drafts.isEmpty || kept.count != existing.count else { continue }
            var annotations = kept
            for draft in drafts {
                let reference = add(
                    draft, page: page, layer: layerReferences[draft.layerID], layerName: layerNames[draft.layerID],
                    date: dateValue, to: &update, compress: compress)
                annotations.append(.reference(reference))
                written += 1
            }
            var dictionary = page.dictionary
            dictionary["Annots"] = annotations.isEmpty ? nil : .array(annotations)
            update.replace(page.reference, with: .dictionary(dictionary))
        }

        var catalog = file.catalog
        if let labels = export.metadata?.pageLabels { catalog["PageLabels"] = labels }
        catalog["OCProperties"] = optionalContent(file: file, layers: export.layers, references: layerReferences)
        catalog[markerKey] = .integer(written)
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
        let skipped = Set(export.annotations.map(\.page)).filter { $0 >= pages.count }.count
        let data = update.serialized(file: file, baseLength: file.bytes.count, trailer: trailer)
        return Result(data: data, annotationCount: written, skippedPages: skipped)
    }

    private static func add(
        _ draft: PDFAnnotationDraft, page: PDFPageEntry, layer: PDFReference?, layerName: String?, date: PDFValue,
        to update: inout PDFUpdate, compress: (Data) -> Data?
    ) -> PDFReference {
        let geometry = page.geometry
        let scale = geometry.scale
        let rect = geometry.user(draft.bounds)
        var annotation = PDFDictionary([
            "Type": .name("Annot"), "Subtype": .name(draft.subtype.rawValue), "Rect": .rect(rect),
            "P": .reference(page.reference), "NM": .text(draft.name), "F": .integer(4), "M": date,
        ])
        if let layer { annotation["OC"] = .reference(layer) }
        if let layerName { annotation["T"] = .text(layerName) }
        if let contents = draft.contents { annotation["Contents"] = .text(contents) }
        if let colour = draft.colour { annotation["C"] = .array(colour.map { .rounded(.real($0)) }) }
        switch draft.subtype {
        case .ink:
            annotation["InkList"] = .array(draft.inkList.map { points in
                .array(points.flatMap { point -> [PDFValue] in
                    let user = geometry.user(point)
                    return [.rounded(.real(user.x)), .rounded(.real(user.y))]
                })
            })
            if let width = draft.lineWidth {
                annotation["BS"] = .dictionary(PDFDictionary(["Type": .name("Border"), "W": .rounded(.real(width * scale)), "S": .name("S")]))
            }
        case .freeText:
            let colour = (draft.colour ?? [0, 0, 0]).map { PDFSerializer.format($0) }.joined(separator: " ")
            let size = PDFSerializer.format(((draft.fontSize ?? 12) * scale * 100).rounded() / 100)
            annotation["DA"] = .text("\(colour) rg /Helv \(size) Tf")
            annotation["Q"] = .integer(1)
            annotation["BS"] = .dictionary(PDFDictionary(["W": .integer(0)]))
        case .stamp:
            if let name = draft.stampName { annotation["Name"] = .name(name) }
        }
        annotation["AP"] = .dictionary(PDFDictionary([
            "N": .reference(appearance(draft.appearance, bounds: draft.bounds, geometry: geometry, to: &update, compress: compress)),
        ]))
        return update.add(.dictionary(annotation))
    }

    private static func appearance(
        _ draft: PDFAppearanceDraft, bounds: CGRect, geometry: PDFPageGeometry, to update: inout PDFUpdate,
        compress: (Data) -> Data?
    ) -> PDFReference {
        var images = PDFDictionary()
        for (name, image) in draft.images.sorted(by: { $0.key < $1.key }) {
            images[name] = .reference(add(image, to: &update, compress: compress))
        }
        let toUser = geometry.matrix.map { PDFSerializer.format(($0 * 1_000_000).rounded() / 1_000_000) }.joined(separator: " ")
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

    private static func optionalContent(file: PDFFile, layers: [PDFLayerDraft], references: [Int64: PDFReference]) -> PDFValue? {
        var properties = file.resolve(file.catalog["OCProperties"]).dictionary ?? PDFDictionary()
        let previous = file.resolve(properties["OCGs"]).array ?? []
        let ours = Set(previous.compactMap { entry -> PDFReference? in
            guard let reference = entry.reference, file.object(reference).dictionary?[layerKey] != nil else { return nil }
            return reference
        })
        func strip(_ values: [PDFValue]) -> [PDFValue] {
            values.compactMap { value in
                if let reference = value.reference, ours.contains(reference) { return nil }
                if case .array(let nested) = file.resolve(value) {
                    let remaining = strip(nested)
                    if remaining.isEmpty || remaining.allSatisfy({ $0.stringData != nil }) { return nil }
                    return .array(remaining)
                }
                return value
            }
        }
        let added = layers.compactMap { layer in references[layer.id].map { (layer, $0) } }
        let groups = strip(previous) + added.map { .reference($0.1) }
        guard !groups.isEmpty else { return nil }
        properties["OCGs"] = .array(groups)
        var defaults = file.resolve(properties["D"]).dictionary ?? PDFDictionary()
        var on = strip(file.resolve(defaults["ON"]).array ?? [])
        var off = strip(file.resolve(defaults["OFF"]).array ?? [])
        for (layer, reference) in added {
            if layer.isVisible { on.append(.reference(reference)) } else { off.append(.reference(reference)) }
        }
        defaults["ON"] = on.isEmpty ? nil : .array(on)
        defaults["OFF"] = off.isEmpty ? nil : .array(off)
        var order = strip(file.resolve(defaults["Order"]).array ?? [])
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

/// What a file says about annotations, for reading other apps' changes back.
struct PDFAnnotationScan: Sendable {
    struct Annotation: Sendable {
        var page: Int
        var subtype: String
        var name: String?
        var isOurs: Bool
        var isHidden: Bool
        var layerID: Int64?
        var rect: CGRect?
        var hasAppearance: Bool
    }

    var annotations: [Annotation] = []
    var hasMarker = false
    var layerVisibility: [Int64: Bool] = [:]

    var ourNames: Set<String> { Set(annotations.filter(\.isOurs).compactMap(\.name)) }

    init(file: PDFFile) throws {
        let catalog = file.catalog
        hasMarker = catalog[PDFAnnotationWriter.markerKey] != nil
        var layersByReference: [PDFReference: Int64] = [:]
        if let properties = file.resolve(catalog["OCProperties"]).dictionary {
            for entry in file.resolve(properties["OCGs"]).array ?? [] {
                guard let reference = entry.reference,
                      let id = file.object(reference).dictionary?[PDFAnnotationWriter.layerKey]?.integer else { continue }
                layersByReference[reference] = Int64(id)
            }
            let defaults = file.resolve(properties["D"]).dictionary ?? PDFDictionary()
            let baseOn = defaults["BaseState"]?.name != "OFF"
            let on = Set((file.resolve(defaults["ON"]).array ?? []).compactMap(\.reference))
            let off = Set((file.resolve(defaults["OFF"]).array ?? []).compactMap(\.reference))
            for (reference, id) in layersByReference {
                layerVisibility[id] = off.contains(reference) ? false : on.contains(reference) ? true : baseOn
            }
        }
        for (index, page) in try file.pages().enumerated() {
            for entry in file.resolve(page.dictionary["Annots"]).array ?? [] {
                guard let annotation = file.resolve(entry).dictionary else { continue }
                let numbers = file.resolve(annotation["Rect"]).array?.compactMap { file.resolve($0).double } ?? []
                annotations.append(Annotation(
                    page: index,
                    subtype: annotation["Subtype"]?.name ?? "",
                    name: annotation["NM"]?.text,
                    isOurs: PDFAnnotationWriter.isOurs(annotation),
                    isHidden: (annotation["F"]?.integer ?? 0) & 2 != 0,
                    layerID: annotation["OC"]?.reference.flatMap { layersByReference[$0] },
                    rect: numbers.count == 4
                        ? CGRect(x: min(numbers[0], numbers[2]), y: min(numbers[1], numbers[3]),
                                 width: abs(numbers[2] - numbers[0]), height: abs(numbers[3] - numbers[1]))
                        : nil,
                    hasAppearance: file.resolve(annotation["AP"]).dictionary?["N"] != nil))
            }
        }
    }
}
