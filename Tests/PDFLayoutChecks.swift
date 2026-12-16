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
        for page in pages.indices {
            let points = [CGPoint(x: 150, y: 250), CGPoint(x: 400, y: 250), CGPoint(x: 400, y: 370)]
            let path = "1 0 0 RG 14 w 150 250 m 400 250 l 400 370 l S"
            export.annotations.append(PDFAnnotationDraft(
                subtype: .ink, name: "volti:42:\(page):ink", layerID: 42, page: page,
                bounds: CGRect(x: 140, y: 240, width: 270, height: 140),
                appearance: PDFAppearanceDraft(content: Data(path.utf8)),
                colour: [1, 0, 0], inkList: [points], lineWidth: 14))
            export.annotations.append(PDFAnnotationDraft(
                subtype: .freeText, name: "volti:42:\(page):text", layerID: 42, page: page,
                bounds: CGRect(x: 110, y: 125, width: 320, height: 64),
                appearance: PDFAppearanceDraft(content: Data("110 125 320 64 re S".utf8)),
                contents: "Tempo", fontSize: 20))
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
