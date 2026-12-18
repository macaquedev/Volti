import Foundation

/// Export both measured layouts with one native editable stroke per source page.
#if !PDF_HOST_BATCH
@main
#endif
struct PDFLayoutChecks {
    static func main() throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let bytes = try Data(contentsOf: input)
        let file = try PDFFile(bytes: Array(bytes))
        let pages = try file.pages()
        precondition(pages.count == 9)
        try checkLinks(file, pages: pages)
        try checkAxisFits(file, pages: pages)
        try checkTextAppearance(file, page: pages[4])
        var export = PDFAnnotationExport(layers: [
            PDFLayerDraft(id: 42, name: "Layout ink", isVisible: true)
        ])
        let textArea = CGRect(x: 2, y: 7, width: 90, height: 45)
        let outer = textArea.insetBy(dx: -6, dy: -9)
        let lines = PDFAnnotationDraft.editableTextBounds(textArea, within: outer, baselines: [17, 27, 37, 47], fontSize: 10)
        precondition(lines.minX == 2 && lines.width == 90 && lines.height == 48)
        precondition(lines.minY + 8 == 14 && lines.minY + 8 + 3 * 12 == 50)
        let tall = PDFAnnotationDraft.editableTextBounds(textArea, within: outer, baselines: [17, 27, 37, 47, 57, 67], fontSize: 10)
        precondition(tall == CGRect(x: 2, y: outer.minY, width: 90, height: outer.height))
        let single = PDFAnnotationDraft.editableTextBounds(textArea, within: outer, baselines: [19], fontSize: 10)
        precondition(single.minY == 11 && single.height == textArea.height)
        for page in pages.indices {
            let points = [CGPoint(x: 150, y: 250), CGPoint(x: 400, y: 250), CGPoint(x: 400, y: 370)]
            let path = "1 0 0 RG 14 w 150 250 m 400 250 l 400 370 l S"
            export.annotations.append(PDFAnnotationDraft(
                subtype: .ink, name: "volti:42:\(page):ink", layerID: 42, page: page,
                bounds: CGRect(x: 140, y: 240, width: 270, height: 140),
                appearance: PDFAppearanceDraft(content: Data(path.utf8)),
                colour: [1, 0, 0], inkList: [points], lineWidth: 14))
            let fontSize = 20.833
            let box = CGRect(x: 110, y: 125, width: 193, height: 93)
            var text = PDFAnnotationDraft(
                subtype: .freeText, name: "volti:42:\(page):text", layerID: 42, page: page,
                bounds: box,
                appearance: PDFAppearanceDraft(content: Data("110 125 193 93 re S".utf8)),
                contents: "Watch the conductor before the last repeat", fontSize: fontSize,
                textBounds: PDFAnnotationDraft.editableTextBounds(
                    CGRect(x: 116, y: 137, width: 181, height: 72), within: box,
                    baselines: [156, 180, 204], fontSize: fontSize))
            if page == 3 || page == 6 {
                // A mark rotated clockwise before the page transform.
                text.clockwiseRotation = 90
                text.bounds = CGRect(x: 110, y: 125, width: 93, height: 193)
                text.textBounds = CGRect(x: 114, y: 131, width: 75, height: 181)
                text.appearance.content = Data("110 125 93 193 re S".utf8)
            }
            export.annotations.append(text)
            let geometry = pages[page].geometry
            let frame = text.textFrame(in: geometry)!
            precondition(frame.bounds.contains(text.bounds) && geometry.box.contains(geometry.user(frame.bounds)))
            // Long notes need slightly more vertical space when regenerated at 1.2 em.
            if page == 0 || page == 6 {
                var long = text
                long.name = "long-note-\(page)"
                long.bounds = CGRect(x: 110, y: 125, width: 193, height: 405)
                long.contents = text.contents! + String(repeating: "\nCue", count: 13)
                let area = PDFAnnotationDraft.editableTextBounds(
                    CGRect(x: 116, y: 137, width: 181, height: 384), within: long.bounds,
                    baselines: (0..<16).map { 156 + 24 * CGFloat($0) }, fontSize: fontSize)
                if page == 6 {
                    long.bounds = CGRect(x: 110, y: 125, width: 405, height: 193)
                    long.textBounds = CGRect(x: long.bounds.maxX - (area.maxY - box.minY), y: 131,
                                             width: area.height, height: area.width)
                } else {
                    let dy = geometry.pageSpaceHeight - long.bounds.maxY
                    long.bounds = long.bounds.offsetBy(dx: 0, dy: dy)
                    long.textBounds = area.offsetBy(dx: 0, dy: dy)
                    precondition(long.textFrame(in: geometry)?.bounds == long.bounds)
                }
                let rect = long.bounds
                long.appearance.content = Data("\(rect.minX) \(rect.minY) \(rect.width) \(rect.height) re S".utf8)
                export.annotations.append(long)
            }
            // An overlay at the bottom of the page must remain on paper.
            if page == 0 {
                var edge = text
                let dy = geometry.pageSpaceHeight - text.bounds.maxY
                edge.bounds = text.bounds.offsetBy(dx: 0, dy: dy)
                edge.textBounds = text.textBounds?.offsetBy(dx: 0, dy: dy)
                precondition(edge.textFrame(in: geometry)?.bounds == edge.bounds)
            }
            for invalid in [nil, CGRect.zero, text.bounds, text.bounds.offsetBy(dx: 1, dy: 1),
                            text.bounds.insetBy(dx: -1, dy: 6), CGRect(x: 120, y: 140, width: 0.00001, height: 30)] {
                text.textBounds = invalid
                precondition(text.textFrame(in: geometry) == nil)
            }
        }
        for (index, aspect) in [PDFExportAspect.standard, .original].enumerated() {
            export.aspect = aspect
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 2])
            let delta = try PDFAnnotationWriter.update(for: file, export: export, compress: { _ in nil })
            precondition(!delta.isEmpty && Data(file.bytes) == bytes)
            try (bytes + delta).write(to: output, options: .withoutOverwriting)
            let reopened = try PDFFile(url: output)
            let result = try reopened.pages()
            precondition(result.count == pages.count)
        }
    }

    private static func checkTextAppearance(_ file: PDFFile, page: PDFPageEntry) throws {
        let annotations = file.resolve(page.dictionary["Annots"]).array!
        let text = annotations.first { file.resolve($0).dictionary?["Subtype"] == .name("FreeText") }!
        let original = Data("/Cour 12 Tf % /Fake 90 Tf\n0 0 1 rg /Helv 19 Tf".utf8)
        var seed = PDFUpdate(file: file)
        var fields = file.resolve(text).dictionary!
        fields["DA"] = .string(original)
        seed.replace(text.reference!, with: .dictionary(fields))
        let bytes = file.bytes + seed.serialized(file: file, baseLength: file.bytes.count, trailer: PDFDictionary())
        let input = try PDFFile(bytes: Array(bytes))

        // The 400 × 950 sheet scales by 800/950. Preserve the comment and colour byte for byte.
        let expected = Data("/Cour 10.1053 Tf % /Fake 90 Tf\n0 0 1 rg /Helv 16 Tf".utf8)
        for mode in [PDFExportAspect.standard, .original] {
            let delta = try PDFAnnotationWriter.update(for: input, export: PDFAnnotationExport(aspect: mode), compress: { _ in nil })
            let output = try PDFFile(bytes: Array(bytes + delta))
            let result = output.resolve(text).dictionary!
            precondition(output.resolve(result["DA"]).stringData == expected)
            precondition(input.resolve(text).dictionary?["DA"] == .string(original))
        }
    }

    private static func checkLinks(_ file: PDFFile, pages: [PDFPageEntry]) throws {
        // Page 6 remains at the same origin. Only the target changes position.
        let source = pages[6]
        var seed = PDFUpdate(file: file)
        let target = PDFValue.reference(pages[4].reference)
        let rotated = PDFValue.reference(pages[7].reference)
        let xyz = PDFValue.name("XYZ")
        let zoom = PDFValue.real(1.75)
        let shared = PDFValue.reference(seed.add(.array([rotated, xyz, .integer(115), .integer(507), zoom])))
        let action = PDFValue.reference(seed.add(.dictionary(PDFDictionary(["S": .name("GoTo"), "D": shared]))))
        let fit = PDFValue.name("FitR")
        let box: [PDFValue] = [.integer(100), .integer(760), .integer(200), .integer(850)]
        let rectangle = PDFValue.array([target, fit] + box)
        let region = PDFValue.reference(seed.add(rectangle))
        let jump = PDFValue.reference(seed.add(.dictionary(PDFDictionary(["S": .name("GoTo"), "D": region]))))
        let links: [PDFDictionary] = [
            PDFDictionary(["Dest": .array([target, xyz, .integer(100), .integer(850), .null])]),
            PDFDictionary(["A": action]),
            PDFDictionary(["Dest": .array([target, xyz, .integer(0), .null, .integer(0)])]),
            PDFDictionary(["A": .dictionary(PDFDictionary([
                "S": .name("GoTo"), "D": .array([target, xyz, .null, .integer(850), zoom])
            ]))]),
            PDFDictionary(["A": .dictionary(PDFDictionary([
                "S": .name("GoToR"), "F": .text("other.pdf"), "D": .array([.integer(0), xyz, .integer(0), .null, zoom])
            ]))]),
            PDFDictionary(["A": .dictionary(PDFDictionary([
                "S": .name("GoToR"), "F": .text("other.pdf"), "D": .array([.integer(4), fit] + box)
            ]))]),
            PDFDictionary(["Dest": .array([target, fit, box[0], box[1], box[2]])]),
            PDFDictionary(["Dest": .array([target, fit, box[0], box[1], box[2], .null])]),
            PDFDictionary(["Dest": .array([target, fit, box[0], box[1], .name("Bad"), box[3]])]),
            PDFDictionary(["Dest": .array([target, fit, box[2], box[1], box[0], box[3]])]),
            PDFDictionary(["Dest": .text("Chorus")]),
            PDFDictionary(["Dest": .array([target, xyz, .integer(100), .integer(850)])]),
            PDFDictionary(["Dest": .array([target, .name("Fit")])]),
            PDFDictionary(["Dest": .array([target, xyz, .integer(0), .integer(1), .integer(-1)])]),
        ]
        let regions = [PDFDictionary(["Dest": rectangle]), PDFDictionary(["A": jump]), PDFDictionary(["Dest": region])]
        let annotations = (links + regions).map { fields -> PDFValue in
            var link = fields
            link["Subtype"] = .name("Link")
            link["Rect"] = .rect(CGRect(x: 20, y: 100, width: 30, height: 10))
            return .reference(seed.add(.dictionary(link)))
        }
        var page = source.dictionary
        page["Annots"] = .array(annotations)
        seed.replace(source.reference, with: .dictionary(page))
        let bytes = file.bytes + seed.serialized(file: file, baseLength: file.bytes.count, trailer: PDFDictionary())
        let input = try PDFFile(bytes: Array(bytes))
        var failures: [String] = []
        for mode in [PDFExportAspect.standard, .original] {
            let delta = try PDFAnnotationWriter.update(for: input, export: PDFAnnotationExport(aspect: mode), compress: { _ in nil })
            let output = try PDFFile(bytes: Array(bytes + delta))
            let result = annotations.map { output.resolve($0).dictionary! }
            let standard = mode == .standard
            func check(_ entry: PDFValue?, _ page: PDFValue, _ x: Double?, _ y: Double?, _ zoom: PDFValue) {
                let values = output.resolve(entry).array!
                precondition(values.count == 5 && values[0] == page && values[1] == xyz && values[4] == zoom)
                for (v, expected) in zip(values[2...3], [x, y]) {
                    if let expected { precondition(abs(v.double! - expected) < 0.001) }
                    else { precondition(v == .null) }
                }
            }
            check(result[0]["Dest"], target, standard ? 222.2105 : 84.2105, 715.7895, .null)
            let changed = output.resolve(result[1]["A"]).dictionary!["D"]
            check(changed, rotated, standard ? 109.9798 : 88.9545, standard ? 512.1212 : 391.7727, zoom)
            check(result[2]["Dest"], target, standard ? 138 : 0, nil, .integer(0))
            check(result[3]["A"]?.dictionary?["D"], target, nil, 715.7895, zoom)
            precondition(result[1]["A"]?.reference != nil && changed?.reference != nil)
            precondition(output.resolve(shared) == input.resolve(shared) && output.resolve(action) == input.resolve(action))
            for i in 4..<links.count { precondition(output.resolve(annotations[i]) == input.resolve(annotations[i])) }

            // The 400 × 950 target scales by 800/950. Standard adds a 138 pt left inset.
            let inset = standard ? 138.0 : 0
            let expected = [84.2105 + inset, 640, 168.4211 + inset, 715.7895]
            for link in result.dropFirst(links.count) {
                let entry = link["Dest"] ?? output.resolve(link["A"]).dictionary?["D"]
                let values = output.resolve(entry).array!
                precondition(values.count == 6 && values[0] == target && values[1] == fit)
                let actual = values.dropFirst(2).compactMap(\.double)
                if actual.count != 4 || !zip(actual, expected).allSatisfy({ abs($0 - $1) < 0.001 }) {
                    failures.append("\(mode) FitR \(actual) expected \(expected)")
                }
            }
            precondition(output.resolve(region) == rectangle && output.resolve(jump) == input.resolve(jump))
        }
        precondition(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private static func checkAxisFits(_ file: PDFFile, pages: [PDFPageEntry]) throws {
        // An unchanged source page points into a scaled portrait and a rotated target.
        let source = pages[6]
        var seed = PDFUpdate(file: file)
        var records: [(kind: String, page: Int, carrier: Int, target: PDFValue, annotation: PDFValue, shared: PDFValue)] = []
        for (mode, isHorizontal) in [("FitH", true), ("FitBH", true), ("FitV", false), ("FitBV", false)] {
            for index in [4, 7] {
                let coordinate = PDFValue.integer(index == 4 ? (isHorizontal ? 850 : 100) : (isHorizontal ? 507 : 115))
                let target = PDFValue.reference(pages[index].reference)
                let destination = PDFValue.array([target, .name(mode), coordinate])
                let indirectDestination = PDFValue.reference(seed.add(destination))
                let action = PDFValue.reference(seed.add(.dictionary(PDFDictionary(["S": .name("GoTo"), "D": indirectDestination]))))
                let remote = PDFDictionary([
                    "S": .name("GoToR"), "F": .text("elsewhere.pdf"), "D": .array([.integer(index), .name(mode), coordinate])
                ])
                for (carrier, link) in [
                    PDFDictionary(["Dest": destination]),
                    PDFDictionary(["A": .dictionary(PDFDictionary(["S": .name("GoTo"), "D": indirectDestination]))]),
                    PDFDictionary(["A": action]),
                    PDFDictionary(["A": .dictionary(remote)]),
                    PDFDictionary(["Dest": .array([target, .name(mode), .null])]),
                    PDFDictionary(["Dest": .array([target, .name(mode), .name("Bad")])]),
                    PDFDictionary(["Dest": .array([target, .name(mode)])]),
                    PDFDictionary(["Dest": .array([target, .name(mode), coordinate, .integer(0)])]),
                ].enumerated() {
                    var annotation = link
                    annotation["Subtype"] = .name("Link")
                    annotation["Rect"] = .rect(CGRect(x: 20, y: 100, width: 30, height: 10))
                    records.append((mode, index, carrier, target, .reference(seed.add(.dictionary(annotation))), indirectDestination))
                }
            }
        }
        var page = source.dictionary
        page["Annots"] = .array(records.map(\.annotation))
        seed.replace(source.reference, with: .dictionary(page))
        let bytes = file.bytes + seed.serialized(file: file, baseLength: file.bytes.count, trailer: PDFDictionary())
        let input = try PDFFile(bytes: Array(bytes))
        var failures: [String] = []
        for aspect in [PDFExportAspect.standard, .original] {
            let update = try PDFAnnotationWriter.update(for: input, export: PDFAnnotationExport(aspect: aspect), compress: { _ in nil })
            let output = try PDFFile(bytes: Array(bytes + update))
            let standard = aspect == .standard
            for (mode, pageIndex, carrier, target, annotation, shared) in records {
                let result = output.resolve(annotation).dictionary!
                let original = input.resolve(annotation).dictionary!
                precondition(output.resolve(shared) == input.resolve(shared))
                if carrier == 2 {
                    precondition(result["A"]?.reference != nil)
                    precondition(output.resolve(original["A"]) == input.resolve(original["A"]))
                }
                if carrier >= 3 {
                    precondition(output.resolve(annotation) == input.resolve(annotation))
                    continue
                }
                let entry = result["Dest"] ?? output.resolve(result["A"]).dictionary?["D"]
                let values = output.resolve(entry).array!
                precondition(values.count == 3 && values[0] == target && values[1] == .name(mode))
                let isHorizontal = mode.hasSuffix("H")
                let expected: Double
                if pageIndex == 4 {
                    expected = isHorizontal ? 715.7895 : (standard ? 222.2105 : 84.2105)
                } else {
                    expected = isHorizontal ? (standard ? 512.1212 : 391.7727) : (standard ? 109.9798 : 88.9545)
                }
                let actual = values[2].double
                if actual.map({ abs($0 - expected) < 0.001 }) != true {
                    failures.append("\(aspect.rawValue) \(mode) page \(pageIndex + 1) carrier \(carrier): \(String(describing: actual)) expected \(expected)")
                }
            }
        }
        precondition(failures.isEmpty, failures.joined(separator: "\n"))
    }
}
