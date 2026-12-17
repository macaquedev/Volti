import Foundation

@main
enum TextDocumentChecks {
    static func main() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        func parse(_ data: Data, _ type: String) throws -> TextDocument {
            let url = folder.appendingPathComponent("sample." + type)
            try data.write(to: url)
            return try TextDocument.read(url)
        }
        func reject(_ data: Data, _ type: String, line: UInt = #line) throws {
            do { _ = try parse(data, type); preconditionFailure("Accepted unsupported document at line \(line)") }
            catch is CocoaError {}
        }
        let fixture = try WordDocumentChecks.run()
        guard case .word(let word) = try parse(fixture, "DOCX") else { preconditionFailure() }
        precondition(word.runs.map(\.fontName) == ["TimesNewRomanPS-BoldMT", "TimesNewRomanPSMT"])
        precondition(word.runs.map(\.text).joined() == "Test 4731 Word\nCue and pause.")
        if let path = CommandLine.arguments.dropFirst().first {
            guard case .word(let captured) = try TextDocument.read(URL(fileURLWithPath: path)),
                  captured == word else { preconditionFailure() }
        }
        var wordLayout = TextPageLayout(style: .word)
        precondition(abs(wordLayout.left - 61.6) < 0.001 && wordLayout.lineWidth == 468)
        var wordLine = TextPageLayout.Line()
        wordLine.include(size: 12, ascender: 10.7, descender: -2.59, family: "Times New Roman", style: .word)
        for y in [74.4, 86.0] {
            let actual = try wordLayout.baseline(for: wordLine)
            precondition(abs(y - actual) < 0.001)
        }
        precondition(wordLayout.number == 1)
        print("PASS: staged DOCX document, regular and bold Times, letter margins and baselines")
        // 54 lines of 12-point leading fill the 648-point body exactly.
        var exact = TextPageLayout(style: .word)
        var tenPoint = TextPageLayout.Line()
        tenPoint.include(size: 10, ascender: 8.91, descender: -2.16, family: "Times New Roman", style: .word)
        for page in 1...512 {
            for index in 0..<54 {
                let y = try exact.baseline(for: tenPoint)
                precondition(exact.number == page && abs(y - (72.8 + CGFloat(index) * 9.6)) < 0.001)
            }
        }
        do {
            _ = try exact.baseline(for: tenPoint)
            preconditionFailure("Expected a page limit error")
        } catch let error as CocoaError {
            precondition(error.code == .fileReadTooLarge)
        }
        print("PASS: exact-fit Word pages through the 512-page limit")
        let plain = "Volti test 4731\nDolce\n\nAllegro con brio"
        for encoded in [Data(plain.utf8), Data(("\u{feff}" + plain).utf8),
                        plain.replacingOccurrences(of: "\n", with: "\r\n").data(using: .utf16)!] {
            guard case .plain(let value) = try parse(encoded, "TXT"), value == plain else { preconditionFailure() }
        }
        for bytes in [Data([0xff, 0xfe, 65, 0, 0x34, 0xd8, 0x1e, 0xdd]),
                      Data([0xfe, 0xff, 0, 65, 0xd8, 0x34, 0xdd, 0x1e])] {
            guard case .plain("A𝄞") = try parse(bytes, "txt") else { preconditionFailure() }
            try reject(bytes.prefix(5), "txt")
            try reject(bytes + Data([0]), "txt")
        }
        let rich = Data(#"{\rtf1\ansi{\b Volti test 4731}\par\i Dolce\i0\par\par Allegro con brio.}"#.utf8)
        guard case .rich(let value, false) = try parse(rich, "rtf"), value == rich else { preconditionFailure() }
        let styled = Data(#"{\rtf1\ansi{\fonttbl{\f0 Times New Roman;}}\f0\fs50\b Andante\b0}"#.utf8)
        guard case .rich(let decoded, true) = try parse(styled, "rtf"), decoded == styled else { preconditionFailure() }
        guard case .rich(_, false) = try parse(Data(#"{\rtf1\ansi \\fonttbl}"#.utf8), "rtf") else { preconditionFailure() }
        _ = try parse(Data(#"{\rtf1\ansi \{escaped\} \\}"#.utf8), "RTF")
        try reject(Data(), "txt")
        try reject(Data([70, 0, 1]), "txt")
        try reject(Data(repeating: 65, count: TextDocument.maxBytes + 1), "txt")
        try reject(rich, "doc")
        try reject(rich, "docx")
        try reject(Data("<html></html>".utf8), "rtf")
        try reject(rich.dropLast(), "rtf")
        for word in ["field", "OBJECT", "pict", "bin1", "NeXTGraphic", "fromhtml", "filetbl"] {
            try reject(Data(("{\\rtf1{\\" + word + " value}}").utf8), "rtf")
        }
        try reject(Data(("{\\rtf1" + String(repeating: "{", count: 128) + String(repeating: "}", count: 129)).utf8), "rtf")
        print("PASS: staged text encoding and newlines, RTF control words, resource and input limits")
        for rich in [false, true] {
            var layout = TextPageLayout(style: rich ? .fontlessRTF : .plain)
            var positions: [CGFloat] = []
            for _ in 0..<4 { positions.append(try layout.baseline()) }
            let expected: [CGFloat] = rich ? [26.8, 42.8, 58.8, 74.8] : [26.4, 37.6, 48.8, 60]
            precondition(zip(positions, expected).allSatisfy { abs($0 - $1) < 0.001 })
            precondition(abs(layout.left - 10.4) < 0.001)
            precondition(layout.lineWidth == 739)
            let lines = rich ? 48 : 68
            for _ in positions.count..<lines { _ = try layout.baseline() }
            precondition(layout.number == 1)
            let next = try layout.baseline()
            precondition(layout.number == 2 && abs(next - (rich ? 20.4 : 16)) < 0.001)
            do {
                for _ in 0..<((lines + 1) * 512) { _ = try layout.baseline() }
                preconditionFailure("Unbounded output")
            } catch let error as CocoaError { precondition(error.code == .fileReadTooLarge) }
        }
        // Font metrics in thousandths of an em from the synthetic reference
        // PDFs. Verify both a transition after each line and repeated runs.
        let metrics: [(CGFloat, CGFloat, CGFloat, String)] = [
            (25, 891, -216, "Times New Roman"), (10, 833, -300, "Courier New"),
            (13, 891, -216, "Times New Roman"), (12, 770, -230, "Helvetica")
        ]
        let lines = metrics.map { size, ascent, descent, family in
            var line = TextPageLayout.Line()
            line.include(size: size, ascender: size * ascent / 1000, descender: size * descent / 1000, family: family, style: .styledRTF)
            return line
        }
        var single = TextPageLayout(style: .styledRTF)
        let positions = try lines.prefix(3).map { try single.baseline(for: $0) }
        precondition(zip(positions, [33.6, 46.4, 59.6]).allSatisfy { abs($0 - $1) < 0.001 })
        var repeated = TextPageLayout(style: .styledRTF)
        let expected: [[CGFloat]] = [
            [33.6, 58.4, 83.2, 108], [120.8, 131.2, 141.6, 152],
            [165.2, 178, 190.8, 203.6], [216, 228, 240, 252]
        ]
        for (line, baselines) in zip(lines, expected) {
            for target in baselines {
                let y = try repeated.baseline(for: line)
                precondition(abs(y - target) < 0.001)
            }
        }
        print("PASS: letter page clip, TXT/RTF baseline positions, page transitions and output limit")
    }
}
