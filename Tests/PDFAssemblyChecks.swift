import Foundation

#if !PDF_HOST_BATCH
@main
#endif
struct PDFAssemblyChecks {
    /// The initial table reserves 4. A subsequent hybrid revision supplies
    /// its value in object stream 5 and switches to the new catalog.
    private static func checkHybridReferences(streamPrev: Bool, tableFree: Bool = false) throws {
        var bytes = Data("%PDF-1.7\n".utf8)
        func append(_ text: String) { bytes.append(contentsOf: text.utf8) }
        func object(_ number: Int, _ body: String) -> String {
            let row = String(format: "%010d 00000 n\r\n", bytes.count)
            append("\(number) 0 obj\n\(body)\nendobj\n")
            return row
        }
        let catalog = object(1, "<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [] /D << /BaseState /ON >> >> >>")
        let pages = object(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
        let page = object(3, "<< /Type /Page /Parent 2 0 R /Resources << >> /MediaBox [0 0 100 100] >>")
        let previous = bytes.count
        append("xref\n0 5\n0000000004 65535 f\r\n" + catalog + pages + page + "0000000000 00000 f\r\n")
        append("trailer\n<< /Root 1 0 R /Size 5 >>\nstartxref\n\(previous)\n%%EOF\n")
        let objects = object(5, "<< /Type /ObjStm /N 1 /First 4 /Length 8 >>\nstream\n4 0 /OFF\nendstream")
        let supplement = bytes.count
        let prev = streamPrev ? " /Prev \(previous)" : ""
        let stream = object(6, "<< /Type /XRef /Size 8 /Index [4 1] /W [1 1 1] /Length 3\(prev) >>\nstream\n\u{2}\u{5}\u{0}\nendstream")
        let updated = object(7, "<< /Type /Catalog /Pages 2 0 R /OCProperties << /OCGs [] /D << /BaseState 4 0 R >> >> >>")
        let table = bytes.count
        let rows = tableFree ? "4 4\n0000000000 00001 f\r\n" : "5 3\n"
        append("xref\n0 1\n0000000000 65535 f\r\n" + rows + objects + stream + updated)
        append("trailer\n<< /Root 7 0 R /Size 8 /XRefStm \(supplement) /Prev \(previous) >>\nstartxref\n\(table)\n%%EOF\n")
        let original = bytes
        func state() throws -> PDFValue {
            let file = try PDFFile(bytes: Array(bytes))
            precondition(file.catalogReference?.number == 7)
            let pages = try file.pages()
            precondition(pages.count == 1)
            return file.resolve(file.optionalContent.defaults["BaseState"])
        }
        let initial = try state()
        precondition(initial == (tableFree ? .null : .name("OFF")))
        guard !tableFree else { return }
        for freed in [false, true] {
            bytes = original
            let row = freed ? "0000000000 00001 f\r\n" : object(4, "/ON")
            let offset = bytes.count
            append("xref\n4 1\n\(row)trailer\n<< /Root 7 0 R /Size 8 /Prev \(table) >>\nstartxref\n\(offset)\n%%EOF\n")
            let current = try state()
            precondition(current == (freed ? .null : .name("ON")))
        }
    }

    static func main() throws {
        try checkHybridReferences(streamPrev: false)
        try checkHybridReferences(streamPrev: true)
        try checkHybridReferences(streamPrev: true, tableFree: true)
        try checkNamedLinks()
        try checkRepeatedReplies()
        try checkRepeatedPageImages()
        let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        let first = try PDFFile(url: urls[0])
        let second = try PDFFile(url: urls[1])
        precondition(!first.usesXRefStreams && second.usesXRefStreams)
        precondition(second.entries.values.contains { if case .compressed = $0 { true } else { false } })
        let originals = [first.bytes, second.bytes]

        func rejects(_ operation: () throws -> Void) {
            do { try operation() } catch { return }
            preconditionFailure("Invalid assembly accepted")
        }
        var output = PDFPageAssembly()
        rejects { _ = try output.document() }
        for invalid in [-1..<1, 0..<5, 4..<5, 2..<2] {
            rejects { try output.append(file: first, pages: invalid) }
        }
        try output.append(file: first, pages: 1..<3)
        try output.document().write(to: urls[2], options: .withoutOverwriting)
        try output.append(file: second, pages: 2..<3)
        try output.append(file: first, pages: 1..<3)
        try output.document().write(to: urls[3], options: .withoutOverwriting)
        var reordered = PDFPageAssembly()
        let input = try PDFPageAssembly.Source(first)
        try reordered.append(input, selecting: [(1, 90), (2, -90), (1, -90), (2, 180)])
        rejects { _ = try reordered.document(pageOrder: [0, 1, 1, 2]) }
        try reordered.document(pageOrder: [1, 0, 2, 3], includeSourceInfo: false).write(to: urls[7], options: .withoutOverwriting)
        try checkPlaceholders(score: first, label: Data(contentsOf: urls[4]), standalone: urls[5], mixed: urls[6])
        precondition(first.bytes == originals[0] && second.bytes == originals[1])
    }

    /// Named targets live in the original catalog, which is discarded on assembly.
    private static func checkNamedLinks() throws {
        var writer = PDFUpdate()
        let root = writer.reserve()
        let pages = (0..<512).map { _ in writer.reserve() }
        let omitted = PDFValue.array([.reference(pages[2]), .name("Fit")])
        let shared = PDFValue.reference(writer.add(.dictionary(PDFDictionary(["S": .name("GoTo"), "D": .text("Coda")]))))
        let remote = PDFValue.dictionary(PDFDictionary(["S": .name("GoToR"), "F": .text("other.pdf"), "D": .text("Excluded")]))
        let missing = PDFValue.dictionary(PDFDictionary(["S": .name("GoTo")]))
        let unknown = PDFValue.dictionary(PDFDictionary(["S": .name("GoTo"), "D": .text("Unknown")]))
        var links: [PDFDictionary] = [
            PDFDictionary(["Dest": .name("Chorus")]),
            PDFDictionary(["A": .dictionary(PDFDictionary(["S": .name("GoTo"), "D": .text("Coda")]))]),
            PDFDictionary(["Dest": .text("Excluded")]),
            PDFDictionary(["A": .dictionary(PDFDictionary(["S": .name("GoToR"), "F": .text("other.pdf"), "D": .text("Coda")]))]),
            PDFDictionary(["A": shared]), PDFDictionary(["A": shared]),
            PDFDictionary(["A": remote]), PDFDictionary(["A": missing]), PDFDictionary(["A": unknown]),
        ]
        let firstChain = links.count
        let excluded = PDFValue.reference(writer.add(.dictionary(PDFDictionary([
            "S": .name("GoTo"), "D": .text("Excluded"), "TestMarker": .name("OmittedAction"),
        ]))))
        let mixed = PDFValue.array([remote, excluded, shared])
        for next in [excluded, shared, mixed, .reference(writer.add(mixed)), .array([excluded])] {
            links.append(PDFDictionary(["A": .dictionary(PDFDictionary([
                "S": .name("GoTo"), "D": .text("Coda"), "Next": next,
            ]))]))
        }
        let firstAction = links.count
        for destination in [omitted, .name("LegacyExcluded"), .text("Excluded")] {
            let action = PDFValue.dictionary(PDFDictionary([
                "S": .name("GoTo"), "D": destination, "TestMarker": .name("OmittedAction"),
            ]))
            links.append(PDFDictionary(["A": action]))
            links.append(PDFDictionary(["A": .reference(writer.add(action))]))
        }
        let annotations = links.map { link -> PDFValue in
            var item = link
            item["Subtype"] = .name("Link")
            item["Rect"] = .rect(CGRect(x: 50, y: 50, width: 100, height: 20))
            return .reference(writer.add(.dictionary(item)))
        }
        for page in pages {
            var leaf = PDFDictionary(["Type": .name("Page"), "Parent": .reference(root)])
            if page == pages[0] { leaf["Annots"] = .array(annotations) }
            writer.replace(page, with: .dictionary(leaf))
        }
        writer.replace(root, with: .dictionary(PDFDictionary([
            "Type": .name("Pages"), "Count": .integer(pages.count), "Kids": .array(pages.map(PDFValue.reference)),
            "MediaBox": .rect(CGRect(x: 0, y: 0, width: 612, height: 792)),
        ])))
        let target = PDFValue.array([.reference(pages[1]), .name("Fit")])
        let names = writer.add(.dictionary(PDFDictionary(["Names": .array([
            .text("Coda"), .dictionary(PDFDictionary(["D": target])),
            .text("Excluded"), .dictionary(PDFDictionary(["D": omitted])),
        ])])))
        let catalog = writer.add(.dictionary(PDFDictionary([
            "Type": .name("Catalog"), "Pages": .reference(root),
            "Dests": .dictionary(PDFDictionary(["Chorus": target, "LegacyExcluded": omitted])),
            "Names": .dictionary(PDFDictionary(["Dests": .dictionary(PDFDictionary(["Kids": .array([.reference(names)])]))])),
        ])))
        let bytes = writer.serialized(trailer: PDFDictionary(["Root": .reference(catalog)]))
        let input = try PDFFile(bytes: Array(bytes))
        // Including the target must retain both direct and indirect action shapes.
        var control = PDFPageAssembly()
        try control.append(file: input, pages: 0..<3)
        let included = try PDFFile(bytes: Array(control.document()))
        let leaves = try included.pages()
        let kept = included.resolve(leaves[0].dictionary["Annots"]).array!
        precondition(kept.count == links.count)
        for (index, link) in kept.dropFirst(firstAction).enumerated() {
            let entry = included.resolve(link).dictionary!["A"]!
            precondition((entry.reference != nil) == !index.isMultiple(of: 2))
            let action = included.resolve(entry).dictionary!
            precondition(action["S"] == .name("GoTo") && action["TestMarker"] == .name("OmittedAction"))
            precondition(action["D"] == .array([.reference(leaves[2].reference), .name("Fit")]))
        }
        let chain = included.resolve(kept[firstChain]).dictionary!["A"]!.dictionary!
        let retained = PDFValue.array([.reference(leaves[2].reference), .name("Fit")])
        precondition(included.resolve(chain["Next"]).dictionary?["D"] == retained)
        for index in [firstChain + 2, firstChain + 3] {
            let parent = included.resolve(kept[index]).dictionary!["A"]!.dictionary!
            let actions = included.resolve(parent["Next"]).array!
            precondition(actions.count == 3 && actions.first == remote)
            precondition(included.resolve(actions[1]).dictionary?["D"] == retained)
        }
        var output = PDFPageAssembly()
        let selection = [(0, 90), (1, 0), (0, 0), (1, -90), (0, 180)] + (3..<pages.count).map { ($0, 0) }
        try output.append(PDFPageAssembly.Source(input), selecting: selection)
        let file = try PDFFile(bytes: Array(output.document()))
        let result = try file.pages()
        precondition(result.count == selection.count)
        var dangling = 0
        for (from, to) in [(0, 1), (2, 3), (4, 1)] {
            let copied = file.resolve(result[from].dictionary["Annots"]).array!.map { file.resolve($0).dictionary! }
            let expected = PDFValue.array([.reference(result[to].reference), .name("Fit")])
            precondition(file.resolve(copied[0]["Dest"]) == expected, "Legacy destination lost")
            precondition(file.resolve(copied[1]["A"]).dictionary?["D"] == expected)
            precondition(copied[2]["Dest"] == nil)
            precondition(file.resolve(copied[3]["A"]).dictionary?["D"] == .text("Coda"))
            precondition(copied[4]["A"]?.reference != nil && copied[4]["A"] == copied[5]["A"])
            precondition(file.resolve(copied[4]["A"]).dictionary?["D"] == expected)
            precondition(copied[6]["A"] == remote && copied[7]["A"] == missing && copied[8]["A"] == unknown)
            precondition(copied.count == links.count)
            for (index, link) in copied[firstChain..<firstAction].enumerated() {
                let parent = file.resolve(link["A"]).dictionary!
                precondition(parent["D"] == expected)
                let next = parent["Next"]
                switch index {
                case 0, 4: if next != nil { dangling += 1 }
                case 1: precondition(next == copied[4]["A"])
                default:
                    if file.resolve(next).array != [remote, copied[4]["A"]!] { dangling += 1 }
                }
            }
            dangling += copied.dropFirst(firstAction).filter { $0["A"] != nil }.count
        }
        // An indirect action must never be queued and left behind as an unreachable object.
        let marked = file.entries.keys.filter { number in
            file.object(PDFReference(number: number, generation: 0)).dictionary?["TestMarker"] == .name("OmittedAction")
        }
        precondition(dangling == 0 && marked.isEmpty, "Excluded links kept \(dangling) actions and \(marked.count) action objects")
        precondition(input.bytes == Array(bytes))
    }

    private static func checkRepeatedReplies() throws {
        var writer = PDFUpdate()
        let root = writer.reserve()
        let a = writer.reserve()
        let b = writer.reserve()
        let rect = PDFValue.rect(CGRect(x: 50, y: 50, width: 20, height: 20))
        let parent = writer.add(.dictionary(PDFDictionary([
            "Subtype": .name("Text"), "Rect": rect, "P": .reference(b), "Contents": .text("Parent"),
        ])))
        let reply = writer.add(.dictionary(PDFDictionary([
            "Subtype": .name("Text"), "Rect": rect, "P": .reference(a), "Contents": .text("Reply"),
            "IRT": .reference(parent), "RT": .name("R"),
        ])))
        let destination = PDFValue.array([.reference(b), .name("XYZ"), .integer(162), .integer(544), .integer(2)])
        let link = writer.add(.dictionary(PDFDictionary([
            "Subtype": .name("Link"), "Rect": rect, "Dest": destination,
        ])))
        for (page, annotations) in [(a, [reply, link]), (b, [parent])] {
            writer.replace(page, with: .dictionary(PDFDictionary([
                "Type": .name("Page"), "Parent": .reference(root),
                "Rotate": .integer(page == b ? 90 : 0), "Annots": .array(annotations.map(PDFValue.reference)),
            ])))
        }
        writer.replace(root, with: .dictionary(PDFDictionary([
            "Type": .name("Pages"), "Count": .integer(2), "Kids": .array([.reference(a), .reference(b)]),
            "MediaBox": .rect(CGRect(x: 0, y: 0, width: 612, height: 792)),
        ])))
        let catalog = writer.add(.dictionary(PDFDictionary(["Type": .name("Catalog"), "Pages": .reference(root)])))
        let bytes = writer.serialized(trailer: PDFDictionary(["Root": .reference(catalog)]))
        let input = try PDFPageAssembly.Source(PDFFile(bytes: Array(bytes)))

        var repeated = PDFPageAssembly()
        try repeated.append(input, selecting: [(0, 0), (1, 0), (0, 90), (1, 90), (0, 180)])
        let assembled = try PDFFile(bytes: Array(repeated.document(pageOrder: [1, 0, 2, 3, 4])))
        let pages = try assembled.pages()
        precondition(pages.map(\.geometry.rotation) == [90, 0, 90, 180, 180])
        let allAnnotations = pages.map { assembled.resolve($0.dictionary["Annots"]).array! }
        let listed = Set(allAnnotations.flatMap { $0 }.compactMap(\.reference))
        precondition(listed.count == 8, "Repeated pages must not share editable annotations")
        for (origin, target) in [(1, 0), (2, 3), (4, 0)] {
            let copiedReply = assembled.resolve(allAnnotations[origin][0]).dictionary!
            let copiedParent = assembled.resolve(allAnnotations[target][0]).dictionary!
            precondition(copiedReply["P"] == .reference(pages[origin].reference))
            precondition(copiedParent["P"] == .reference(pages[target].reference))
            precondition(copiedReply["IRT"] == allAnnotations[target][0],
                         "Reply must point at the listed annotation on the matching or first target occurrence")
            precondition(copiedReply["RT"] == .name("R"))
            let copiedDestination = assembled.resolve(allAnnotations[origin][1]).dictionary?["Dest"]
            precondition(copiedDestination == .array([.reference(pages[target].reference), .name("XYZ"),
                                                      .integer(162), .integer(544), .integer(2)]))
        }
        let textObjects = assembled.entries.keys.filter {
            assembled.object(PDFReference(number: $0, generation: 0)).dictionary?["Subtype"] == .name("Text")
        }
        precondition(textObjects.count == 5, "Reply must not allocate an orphan copy of its parent annotation")

        var excluded = PDFPageAssembly()
        try excluded.append(input, selecting: [(0, 0), (0, 90)])
        let subset = try PDFFile(bytes: Array(excluded.document()))
        for page in try subset.pages() {
            let annotations = subset.resolve(page.dictionary["Annots"]).array!
            let detached = subset.resolve(annotations[0]).dictionary!
            precondition(detached["IRT"] == nil && detached["RT"] == nil)
            precondition(subset.resolve(annotations[1]).dictionary?["Dest"] == nil)
        }
        precondition(!subset.entries.keys.contains {
            subset.object(PDFReference(number: $0, generation: 0)).dictionary?["Contents"] == .text("Parent")
        })
        precondition(input.file.bytes == Array(bytes))
    }

    private static func checkRepeatedPageImages() throws {
        for (pageCount, aliasCount, hasAppearance) in [(1, 2, false), (1, 2, true), (32, 302, false)] {
            var writer = PDFUpdate()
            let root = writer.reserve()
            let pages = (0..<pageCount).map { _ in writer.reserve() }
            let bitmap = Data([11, 107, 233])
            let image = writer.addStream(PDFDictionary([
                "Type": .name("XObject"), "Subtype": .name("Image"), "Width": .integer(1), "Height": .integer(1),
                "BitsPerComponent": .integer(8), "ColorSpace": .name("DeviceRGB"),
            ]), data: bitmap)
            let bounds = PDFValue.rect(CGRect(x: 0, y: 0, width: 100, height: 100))
            var xObjects = PDFDictionary()
            for index in 0..<aliasCount { xObjects["Image\(index)"] = .reference(image) }
            let objectTable = writer.add(.dictionary(xObjects))
            let resources = writer.add(.dictionary(PDFDictionary(["XObject": .reference(objectTable)])))
            for (index, page) in pages.enumerated() {
                var leaf = PDFDictionary(["Type": .name("Page"), "Parent": .reference(root)])
                if hasAppearance && index == 0 {
                    let form = writer.addStream(PDFDictionary([
                        "Type": .name("XObject"), "Subtype": .name("Form"), "BBox": bounds,
                        "Resources": .dictionary(PDFDictionary(["XObject": .reference(objectTable)])),
                    ]), data: Data("/Image0 Do".utf8))
                    let annotation = writer.add(.dictionary(PDFDictionary([
                        "Subtype": .name("Stamp"), "Rect": bounds,
                        "AP": .dictionary(PDFDictionary(["N": .reference(form)])),
                    ])))
                    leaf["Annots"] = .array([.reference(annotation)])
                }
                writer.replace(page, with: .dictionary(leaf))
            }
            writer.replace(root, with: .dictionary(PDFDictionary([
                "Type": .name("Pages"), "Kids": .array(pages.map(PDFValue.reference)), "Count": .integer(pageCount),
                "MediaBox": bounds, "Resources": .reference(resources),
            ])))
            let catalog = writer.add(.dictionary(PDFDictionary(["Type": .name("Catalog"), "Pages": .reference(root)])))
            let bytes = writer.serialized(trailer: PDFDictionary(["Root": .reference(catalog)]))
            let input = try PDFPageAssembly.Source(PDFFile(bytes: Array(bytes)))
            var repeated = PDFPageAssembly()
            try repeated.append(input, selecting: pages.indices.map { ($0, 0) } + [(0, 0), (0, 180)])
            let assembled = try PDFFile(bytes: Array(repeated.document()))
            let copies = try assembled.pages()
            let resourceRefs = copies.compactMap { $0.dictionary["Resources"]?.reference }
            precondition(resourceRefs.count == copies.count && Set(resourceRefs.prefix(pageCount)).count == 1)
            precondition(Set(resourceRefs).count == 3, "Each occurrence group keeps a shared indirect resource dictionary")
            let copiedImages = Set(copies.compactMap { page in
                let resources = assembled.resolve(page.dictionary["Resources"]).dictionary
                let names = assembled.resolve(resources?["XObject"]).dictionary
                precondition(names?.keys.count == aliasCount)
                return names?["Image0"]?.reference
            })
            precondition(copiedImages.count == (hasAppearance ? 3 : 1), "Share only the plain page image")
            for ref in copiedImages {
                let stream = try assembled.fetch(ref, includingStream: true).stream
                precondition(stream?.data == bitmap)
            }
            if hasAppearance {
                let forms = copies.compactMap { page -> PDFReference? in
                    let annotation = assembled.resolve(page.dictionary["Annots"]).array!.first
                    return assembled.resolve(annotation).dictionary?["AP"]?.dictionary?["N"]?.reference
                }
                precondition(Set(forms).count == 3)
                for (index, form) in forms.enumerated() {
                    let formResources = assembled.object(form).dictionary?["Resources"]?.dictionary
                    let pageResources = assembled.resolve(copies[index].dictionary["Resources"]).dictionary
                    precondition(formResources?["XObject"] == pageResources?["XObject"])
                }
            }
            let imageCount = assembled.entries.keys.filter {
                assembled.object(PDFReference(number: $0, generation: 0)).dictionary?["Subtype"] == .name("Image")
            }.count
            precondition(imageCount == copiedImages.count, "Do not add a separate image for the appearance")
            precondition(input.file.bytes == Array(bytes))
        }
    }

    private static func checkPlaceholders(score: PDFFile, label: Data, standalone: URL, mixed: URL) throws {
        var single = PDFPageAssembly()
        try single.appendPlaceholder(label)
        precondition(single.pageCount == 1 && single.placeholderPages == IndexSet(integer: 0))
        try single.document().write(to: standalone, options: .withoutOverwriting)

        var output = PDFPageAssembly()
        var export = PDFAnnotationExport(layers: [PDFLayerDraft(id: 1, name: "Annotations", isVisible: true)],
                                         aspect: .standard)
        for copy in 0...1 {
            if copy == 1 { try output.appendPlaceholder(label) }
            let start = output.pageCount
            try output.append(file: score, pages: 1..<3)
            export.annotations.append(PDFAnnotationDraft(
                subtype: .ink, name: "volti:1:\(start):ink", layerID: 1, page: start,
                bounds: CGRect(x: 45, y: 45, width: 105, height: 105),
                appearance: PDFAppearanceDraft(content: Data("1 0 0 RG 5 w 50 50 m 145 145 l S".utf8)),
                colour: [1, 0, 0], inkList: [[CGPoint(x: 50, y: 50), CGPoint(x: 145, y: 145)]], lineWidth: 5))
        }
        precondition(output.pageCount == 5 && output.placeholderPages == IndexSet(integer: 2))
        export.fixedSizePages = output.placeholderPages
        var data = try output.document()
        let file = try PDFFile(bytes: [UInt8](data))
        data.append(try PDFAnnotationWriter.update(for: file, export: export, compress: { _ in nil }))
        try data.write(to: mixed, options: .withoutOverwriting)
    }
}
