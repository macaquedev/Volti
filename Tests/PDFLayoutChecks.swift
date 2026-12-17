import Foundation

/// Export both measured layouts with one native editable stroke per source page.
@main
struct PDFLayoutChecks {
    static func main() throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let bytes = try Data(contentsOf: input)
        let file = try PDFFile(bytes: Array(bytes))
        let pages = try file.pages()
        precondition(pages.count == 9)
        var export = PDFAnnotationExport(layers: [
            PDFLayerDraft(id: 42, name: "Layout ink", isVisible: true)
        ])
        let textArea = CGRect(x: 2, y: 7, width: 90, height: 45)
        let lines = PDFAnnotationDraft.editableTextBounds(textArea, baselines: [17, 27, 37, 47], fontSize: 10)
        precondition(lines.minX == 2 && lines.width == 90 && lines.height == 48)
        precondition(lines.minY + 8 == 14 && lines.minY + 8 + 3 * 12 == 50)
        let single = PDFAnnotationDraft.editableTextBounds(textArea, baselines: [19], fontSize: 10)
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
            var text = PDFAnnotationDraft(
                subtype: .freeText, name: "volti:42:\(page):text", layerID: 42, page: page,
                bounds: CGRect(x: 110, y: 125, width: 193, height: 93),
                appearance: PDFAppearanceDraft(content: Data("110 125 193 93 re S".utf8)),
                contents: "Watch the conductor before the last repeat", fontSize: fontSize,
                textBounds: PDFAnnotationDraft.editableTextBounds(
                    CGRect(x: 116, y: 137, width: 181, height: 72), baselines: [156, 180, 204], fontSize: fontSize))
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
            // An overlay at the bottom of the page must remain on paper.
            if page == 0 {
                var edge = text
                let dy = geometry.pageSpaceHeight - text.bounds.maxY
                edge.bounds = text.bounds.offsetBy(dx: 0, dy: dy)
                edge.textBounds = text.textBounds?.offsetBy(dx: 0, dy: dy)
                precondition(edge.textFrame(in: geometry)?.bounds == edge.bounds)
            }
            for invalid in [nil, CGRect.zero, text.bounds, text.bounds.offsetBy(dx: 1, dy: 1),
                            CGRect(x: 120, y: 140, width: 0.00001, height: 30)] {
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
}
