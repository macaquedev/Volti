import Foundation
#if canImport(UIKit)
import UIKit
import CoreText
#endif

/// Input is a staged local file. Never ask a web view or a URL-based document
/// reader to interpret imported content or resolve references.
enum TextDocument {
    case plain(String)
    case word(WordDocument)
    case rich(Data, hasFontTable: Bool)

    static let maxBytes = 2 * 1024 * 1024

    static func read(_ url: URL) throws -> Self {
        let type = url.pathExtension.lowercased()
        guard url.isFileURL, ["txt", "rtf", "docx"].contains(type),
              try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
        else { throw CocoaError(.fileReadUnsupportedScheme) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let block = try handle.read(upToCount: 65536), !block.isEmpty {
            try Task.checkCancellation()
            guard block.count <= maxBytes - data.count else { throw CocoaError(.fileReadTooLarge) }
            data.append(block)
        }
        guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if type == "docx" { return .word(try WordDocument.read(data)) }
        if type == "rtf" {
            return .rich(data, hasFontTable: try validateRTF(data))
        }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        // Foundation can silently discard a final half code unit.
        guard !utf16 || data.count.isMultiple(of: 2),
              var text = String(data: data, encoding: utf16 ? .utf16 : .utf8),
              !text.utf8.contains(0) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        if text.first == "\u{feff}" { text.removeFirst() }
        guard !text.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return .plain(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }

    /// Only ordinary text RTF is supported. Reject resource-bearing groups,
    /// binary content and excessive nesting before invoking the native reader.
    private static func validateRTF(_ data: Data) throws -> Bool {
        let unsupported: Set<String> = [
            "object", "objdata", "pict", "shppict", "field", "fldinst", "filetbl", "file",
            "attachment", "nextgraphic", "bin", "htmltag", "fromhtml", "datastore"
        ]
        let invalid = CocoaError(.fileReadCorruptFile)
        guard data.starts(with: #"{\rtf1"#.utf8), !data.contains(0) else { throw invalid }
        var hasFontTable = false
        var depth = 0
        var index = 0
        while index < data.count {
            let byte = data[index]
            index += 1
            switch byte {
            case 123: // {
                depth += 1
                guard depth <= 128 else { throw invalid }
            case 125: // }
                depth -= 1
                if depth == 0 {
                    guard data[index...].allSatisfy({ [9, 10, 13, 32].contains($0) }) else { throw invalid }
                    return hasFontTable
                }
            case 92: // Backslash followed by a control word or escaped symbol.
                guard index < data.count else { throw invalid }
                let start = index
                while index < data.count, (97...122).contains(data[index] | 32) { index += 1 }
                if index == start { index += 1; continue }
                guard index - start <= 32 else { throw invalid }
                let word = String(decoding: data[start..<index], as: UTF8.self).lowercased()
                guard !unsupported.contains(word) else { throw invalid }
                if word == "fonttbl" { hasFontTable = true }
            default: break
            }
        }
        throw invalid
    }
}

extension WordDocument.Run {
    var fontName: String {
        switch (bold, italic) {
        case (true, true): "TimesNewRomanPS-BoldItalicMT"
        case (true, false): "TimesNewRomanPS-BoldMT"
        case (false, true): "TimesNewRomanPS-ItalicMT"
        case (false, false): "TimesNewRomanPSMT"
        }
    }
}

/// Measured letter paper and clip rectangle. Text is laid out at 125% and
/// drawn at 80% of that size. Coordinates here are PDF points from the top.
struct TextPageLayout {
    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let clip = page.insetBy(dx: 4, dy: 8)
    static let scale: CGFloat = 0.8
    enum Style { case plain, fontlessRTF, styledRTF, word }

    let style: Style

    // The supported Word page is letter with 1-inch margins. Scale the
    // document page inside the same outer PDF clip used for TXT and RTF.
    private static let wordBody = page.insetBy(dx: 72, dy: 72)
    var left: CGFloat { Self.clip.minX + (style == .word ? Self.wordBody.minX : 8) * Self.scale }
    var lineWidth: CGFloat { style == .word ? Self.wordBody.width : (Self.page.width - 2 * left) / Self.scale }

    // Paginate in unscaled units from the clip top. Scaling each line before
    // adding it can round a page that fits exactly past the bottom margin.
    private var bottom: CGFloat {
        style == .word ? Self.wordBody.maxY : Self.clip.height / Self.scale
    }

    private(set) var number = 0
    private var nextTop: CGFloat = 0

    init(style: Style) { self.style = style }

    /// A styled line can contain several fonts. Align their baselines and
    /// keep enough room above and below for every run. UIKit descenders are negative.
    struct Line {
        private(set) var above: CGFloat = 0
        private(set) var below: CGFloat = 0

        mutating func include(size: CGFloat, ascender: CGFloat, descender: CGFloat, family: String, style: Style) {
            let height: CGFloat, ascent: CGFloat
            if style == .word {
                // The Word sample uses 1.2 em leading rounded to half points.
                height = (size * 1.2 * 2).rounded() / 2
                ascent = ascender.rounded()
            } else {
                // RTF advances by 1.25 em, rounded before PDF scaling.
                // Center the rounded font metrics in that line box. The reference
                // Helvetica baseline sits 3/8 em below the center of the line.
                height = (size * 1.25).rounded()
                let offset = family == "Helvetica" ? (size * 0.75).rounded() : ascender.rounded() + descender.rounded()
                ascent = (height + offset) / 2
            }
            above = max(above, ascent)
            below = max(below, height - ascent)
        }
    }

    mutating func baseline(for line: Line = Line()) throws -> CGFloat {
        let height: CGFloat, ascent: CGFloat
        switch style {
        case .plain: (height, ascent) = (14, 10)
        case .fontlessRTF: (height, ascent) = (20, 15.5)
        case .styledRTF, .word:
            height = line.above + line.below
            ascent = line.above
            guard height > 0, height <= Self.clip.height / Self.scale else { throw CocoaError(.fileReadCorruptFile) }
        }
        if number == 0 || nextTop + height > bottom {
            guard number < 512 else { throw CocoaError(.fileReadTooLarge) }
            number += 1
            nextTop = style == .word ? Self.wordBody.minY : 0
            if style != .word && number == 1 { nextTop = style == .plain ? 13 : 8 }
        }
        guard nextTop + height <= bottom else { throw CocoaError(.fileReadCorruptFile) }
        defer { nextTop += height }
        return Self.clip.minY + (nextTop + ascent) * Self.scale
    }
}

#if canImport(UIKit)
@MainActor
enum TextDocumentConverter {
    static func pdf(from url: URL) async throws -> Data {
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try TextDocument.read(url).pdf()
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
}

private extension TextDocument {
    private func content() throws -> (text: NSAttributedString, style: TextPageLayout.Style) {
        func text(_ string: String, fontName: String, size: CGFloat) throws -> NSAttributedString {
            guard let font = UIFont(name: fontName, size: size) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: UIColor.black])
        }
        switch self {
        case .plain(let string):
            return (try text(string, fontName: "Courier", size: 13), .plain)
        case .word(let document):
            let styled = NSMutableAttributedString(string: "")
            for run in document.runs {
                try Task.checkCancellation()
                styled.append(try text(run.text, fontName: run.fontName, size: CGFloat(run.pointSize)))
            }
            return (styled, .word)
        case .rich(let data, let hasFontTable):
            // Keep native RTF point sizes. PDF scaling is applied once in draw().
            let parsed = try NSAttributedString(data: data, options: [
                .documentType: NSAttributedString.DocumentType.rtf,
                .sourceTextScaling: 0, .targetTextScaling: 0
            ], documentAttributes: nil)
            guard parsed.length > 0, !parsed.string.contains("\u{fffc}") else { throw CocoaError(.fileReadCorruptFile) }
            // The reference uses regular Helvetica for RTF without a font table.
            guard hasFontTable else { return (try text(parsed.string, fontName: "Helvetica", size: 12), .fontlessRTF) }
            let styled = NSMutableAttributedString(string: parsed.string)
            var start = 0
            while start < parsed.length {
                try Task.checkCancellation()
                var range = NSRange()
                let attributes = parsed.attributes(at: start, effectiveRange: &range)
                guard let font = attributes[.font] as? UIFont, (1...512).contains(font.pointSize) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let color = attributes[.foregroundColor] as? UIColor ?? .black
                styled.setAttributes([.font: font, .foregroundColor: color], range: range)
                start = NSMaxRange(range)
            }
            return (styled, .styledRTF)
        }
    }

    func pdf() throws -> Data {
        let content = try content()
        let output = NSMutableData()
        var page = TextPageLayout.page
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { throw CocoaError(.fileWriteUnknown) }
        try Self.draw(content.text, style: content.style, in: context)
        return output as Data
    }

    static func draw(_ attributed: NSAttributedString, style: TextPageLayout.Style, in context: CGContext) throws {
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var layout = TextPageLayout(style: style)
        func endPage() {
            context.restoreGState()
            context.endPDFPage()
        }
        defer {
            if layout.number > 0 { endPage() }
            context.closePDF()
        }
        var start = 0
        while start < attributed.length {
            try Task.checkCancellation()
            let length = CTTypesetterSuggestLineBreak(typesetter, start, Double(layout.lineWidth))
            guard length > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let previous = layout.number
            var line = TextPageLayout.Line()
            if style == .styledRTF || style == .word {
                var index = start
                while index < start + length {
                    var range = NSRange()
                    guard let font = attributed.attribute(.font, at: index, effectiveRange: &range) as? UIFont else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    line.include(size: font.pointSize, ascender: font.ascender, descender: font.descender,
                                 family: font.familyName, style: style)
                    index = NSMaxRange(range)
                }
            }
            let y = try layout.baseline(for: line)
            if layout.number != previous {
                if previous > 0 { endPage() }
                context.beginPDFPage(nil)
                context.saveGState()
                context.clip(to: TextPageLayout.clip)
                context.scaleBy(x: TextPageLayout.scale, y: TextPageLayout.scale)
                context.textMatrix = .identity
            }
            context.textPosition = CGPoint(x: layout.left / TextPageLayout.scale,
                                           y: (TextPageLayout.page.height - y) / TextPageLayout.scale)
            CTLineDraw(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length)), context)
            start += length
        }
    }
}
#endif
