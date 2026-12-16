import Foundation

@main
struct PDFAssemblyChecks {
    static func main() throws {
        try checkNamedLinks()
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
        let links: [PDFDictionary] = [
            PDFDictionary(["Dest": .name("Chorus")]),
            PDFDictionary(["A": .dictionary(PDFDictionary(["S": .name("GoTo"), "D": .text("Coda")]))]),
            PDFDictionary(["Dest": .text("Excluded")]),
            PDFDictionary(["A": .dictionary(PDFDictionary(["S": .name("GoToR"), "F": .text("other.pdf"), "D": .text("Coda")]))]),
        ]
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
            .text("Excluded"), .array([.reference(pages[2]), .name("Fit")]),
        ])])))
        let catalog = writer.add(.dictionary(PDFDictionary([
            "Type": .name("Catalog"), "Pages": .reference(root),
            "Dests": .dictionary(PDFDictionary(["Chorus": target])),
            "Names": .dictionary(PDFDictionary(["Dests": .dictionary(PDFDictionary(["Kids": .array([.reference(names)])]))])),
        ])))
        let bytes = writer.serialized(trailer: PDFDictionary(["Root": .reference(catalog)]))
        let input = try PDFFile(bytes: Array(bytes))
        var output = PDFPageAssembly()
        let selection = [(0, 90), (1, 0), (0, 0), (1, -90), (0, 180)] + (3..<pages.count).map { ($0, 0) }
        try output.append(PDFPageAssembly.Source(input), selecting: selection)
        let file = try PDFFile(bytes: Array(output.document()))
        let result = try file.pages()
        precondition(result.count == selection.count)
        for (from, to) in [(0, 1), (2, 3), (4, 1)] {
            let copied = file.resolve(result[from].dictionary["Annots"]).array!.map { file.resolve($0).dictionary! }
            let expected = PDFValue.array([.reference(result[to].reference), .name("Fit")])
            precondition(file.resolve(copied[0]["Dest"]) == expected, "Legacy destination lost")
            precondition(file.resolve(copied[1]["A"]).dictionary?["D"] == expected)
            precondition(copied[2]["Dest"] == nil)
            precondition(file.resolve(copied[3]["A"]).dictionary?["D"] == .text("Coda"))
        }
        precondition(input.bytes == Array(bytes))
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
