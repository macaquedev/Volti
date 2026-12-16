import Foundation

/// Use the production incremental writer with hand-authored appearances
/// because the app's PencilKit renderer is unavailable on Linux.
@main
struct PDFExportChecks {
    static func ink(page: Int, y: Int, rgb: [Double]) -> PDFAnnotationDraft {
        let points = [100, 200, 300].map { CGPoint(x: $0, y: y) }
        let path = rgb.map { String($0) }.joined(separator: " ")
            + " RG 10 w 100 \(y) m 200 \(y) l 300 \(y) l S"
        // Collide with the other stroke and a pre-existing source annotation.
        return PDFAnnotationDraft(
            subtype: .ink, name: "volti:7:\(page):ink", layerID: 7, page: page,
            bounds: CGRect(x: 90, y: y - 10, width: 220, height: 20),
            appearance: PDFAppearanceDraft(content: Data(path.utf8)),
            colour: rgb, inkList: [points], lineWidth: 10)
    }

    static func main() throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let bytes = try Data(contentsOf: input)
        let file = try PDFFile(bytes: Array(bytes))
        let pages = try file.pages()
        precondition(pages.count == 5)
        var export = PDFAnnotationExport(layers: [
            PDFLayerDraft(id: 7, name: "Fresh ink", isVisible: true),
            PDFLayerDraft(id: 8, name: "Directions", isVisible: false),
        ])
        for page in 0..<4 {
            export.annotations.append(ink(page: page, y: 100, rgb: [1, 0, 0]))
            export.annotations.append(ink(page: page, y: 200, rgb: [0, 0, 1]))
        }
        export.annotations.append(PDFAnnotationDraft(
            subtype: .freeText, name: "volti:8:0:text", layerID: 8, page: 0,
            bounds: CGRect(x: 110, y: 360, width: 300, height: 60),
            appearance: PDFAppearanceDraft(content: Data("110 360 300 60 re S".utf8)),
            contents: "Après le refrain ♯", colour: [0, 0, 0], fontSize: 28, fontFamily: "Times New Roman"))
        export.annotations.append(PDFAnnotationDraft(
            subtype: .stamp, name: "volti:7:0:stamp", layerID: 7, page: 0,
            bounds: CGRect(x: 140, y: 500, width: 50, height: 50),
            appearance: PDFAppearanceDraft(content: Data("0 0.5 0 rg 140 500 50 50 re f".utf8)),
            contents: "Cue", stampName: "Approved"))

        let delta = try PDFAnnotationWriter.update(for: file, export: export, compress: { _ in nil })
        precondition(!delta.isEmpty && Data(file.bytes) == bytes)
        try (bytes + delta).write(to: output, options: .withoutOverwriting)
        let reopened = try PDFFile(url: output)
        let resultPages = try reopened.pages()
        precondition(resultPages.map(\.geometry) == pages.map(\.geometry))
        precondition(resultPages[4].dictionary == pages[4].dictionary)
        let previous = file.catalog[PDFAnnotationWriter.markerKey]?.integer ?? 0
        precondition(reopened.catalog[PDFAnnotationWriter.markerKey]?.integer == previous + export.annotations.count)
        export.annotations[0].page = pages.count
        do {
            _ = try PDFAnnotationWriter.update(for: file, export: export, compress: { _ in nil })
            preconditionFailure("Out-of-range page was silently accepted")
        } catch is PDFError {}
        let untouched = try Data(contentsOf: input)
        precondition(untouched == bytes)
    }
}
