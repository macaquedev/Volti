import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Only the text and formatting we can reproduce. Never hand document content
/// to a web view, extract files, or follow a relationship supplied by the file.
struct WordDocument: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        var text = ""
        var bold = false
        var italic = false
        var pointSize: Double = 12
    }

    let runs: [Run]

    static func read(_ data: Data) throws -> Self {
        let archive = try WordArchive(data)
        let parser = WordReader()
        for part in WordPart.allCases {
            try Task.checkCancellation()
            try parser.read(archive.contents(of: part), as: part)
        }
        return Self(runs: parser.runs)
    }
}

private enum WordPart: String, CaseIterable {
    case types = "[Content_Types].xml"
    case relationships = "_rels/.rels"
    case document = "word/document.xml"

    var namespace: String {
        switch self {
        case .types: "http://schemas.openxmlformats.org/package/2006/content-types"
        case .relationships: "http://schemas.openxmlformats.org/package/2006/relationships"
        case .document: "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        }
    }
}

private let invalidWordDocument = CocoaError(.fileReadCorruptFile)

/// Single-disk, non-ZIP64 archives only. Read exactly the three required XML
/// parts by central directory name. All offsets and sizes are 16 or 32 bits.
private struct WordArchive {
    private let bytes: [UInt8]
    private struct Entry {
        let method: Int
        let range: Range<Int>
        let size: Int
        let crc: Int
    }
    private var entries: [WordPart: Entry] = [:]

    init(_ data: Data) throws {
        guard data.count <= 2 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        bytes = Array(data)
        let end = bytes.count - 22
        guard end >= 0, dword(end) == 0x06054b50, word(end + 20) == 0,
              dword(end + 4) == 0, word(end + 8) == word(end + 10),
              (3...512).contains(word(end + 10)) else { throw invalidWordDocument }
        let directory = dword(end + 16)
        guard directory + dword(end + 12) == end else { throw invalidWordDocument }
        var cursor = directory
        var names: Set<String> = []
        var ranges: [Range<Int>] = []
        for _ in 0..<word(end + 10) {
            guard cursor + 46 <= end, dword(cursor) == 0x02014b50, word(cursor + 34) == 0 else {
                throw invalidWordDocument
            }
            let flags = word(cursor + 8), method = word(cursor + 10)
            let crc = dword(cursor + 16), compressed = dword(cursor + 20), size = dword(cursor + 24)
            let nameLength = word(cursor + 28), offset = dword(cursor + 42)
            let nameStart = cursor + 46
            cursor = nameStart + nameLength + word(cursor + 30) + word(cursor + 32)
            guard cursor <= end, (1...1024).contains(nameLength), flags & ~0x080e == 0,
                  method == 0 || method == 8, size != 0xffffffff, offset + 30 <= directory,
                  dword(offset) == 0x04034b50, word(offset + 6) == flags,
                  word(offset + 8) == method, word(offset + 26) == nameLength else { throw invalidWordDocument }
            let start = offset + 30 + nameLength + word(offset + 28)
            let finish = start + compressed
            let nameBytes = bytes[nameStart..<(nameStart + nameLength)]
            guard finish <= directory,
                  nameBytes.elementsEqual(bytes[(offset + 30)..<(offset + 30 + nameLength)]),
                  let name = String(bytes: nameBytes, encoding: .utf8),
                  !name.contains("\0"), !name.contains("\\"), !name.hasPrefix("/"),
                  !name.split(separator: "/").contains(".."), names.insert(name.lowercased()).inserted
            else { throw invalidWordDocument }
            var checksum = offset + 14, entryEnd = finish
            if flags & 8 != 0 {
                guard finish + 12 <= directory else { throw invalidWordDocument }
                checksum = finish + (dword(finish) == 0x08074b50 ? 4 : 0)
                entryEnd = checksum + 12
            }
            guard entryEnd <= directory, dword(checksum) == crc,
                  dword(checksum + 4) == compressed, dword(checksum + 8) == size else { throw invalidWordDocument }
            ranges.append(offset..<entryEnd)
            if let part = WordPart(rawValue: name) {
                entries[part] = Entry(method: method, range: start..<finish, size: size, crc: crc)
            }
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        guard cursor == end, !zip(ranges, ranges.dropFirst()).contains(where: { $0.overlaps($1) }) else {
            throw invalidWordDocument
        }
    }

    private func word(_ p: Int) -> Int { Int(bytes[p]) | Int(bytes[p + 1]) << 8 }
    private func dword(_ p: Int) -> Int { word(p) | word(p + 2) << 16 }

    func contents(of part: WordPart) throws -> Data {
        guard let entry = entries[part], entry.size > 0, !entry.range.isEmpty else { throw invalidWordDocument }
        let limit = part == .document ? 2 * 1024 * 1024 : 256 * 1024
        guard entry.size <= limit else { throw CocoaError(.fileReadTooLarge) }
        let result: Data
        if entry.method == 0 {
            guard entry.range.count == entry.size else { throw invalidWordDocument }
            result = Data(bytes[entry.range])
        } else {
            result = try Deflate.decode(bytes[entry.range], format: .raw, limit: entry.size)
        }
        guard result.count == entry.size, try Deflate.checksum(result) == entry.crc else { throw invalidWordDocument }
        return result
    }
}

private final class WordReader: NSObject, XMLParserDelegate {
    private var part: WordPart = .types
    private var foundPart = false
    private var stack: [String] = []
    private var wordPrefixes: [String: [Bool]] = [:]
    private var elements = 0
    private var failed = false
    private var paragraph = false
    private var section = false
    private var current = WordDocument.Run()
    private var textBytes = 0
    private(set) var runs: [WordDocument.Run] = []

    func read(_ data: Data, as part: WordPart) throws {
        // Reject declarations (including DTDs) before XMLParser sees any data.
        guard !data.contains(0), data.range(of: Data("<!".utf8)) == nil,
              String(data: data, encoding: .utf8) != nil else { throw invalidWordDocument }
        self.part = part
        foundPart = false
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = part == .document
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        let success = parser.parse()
        try Task.checkCancellation()
        guard success, !failed, parser.parserError == nil, foundPart, stack.isEmpty else { throw invalidWordDocument }
    }

    // XMLParser resolves element names but leaves attribute names qualified.
    // A Word prefix can be renamed or temporarily rebound inside a paragraph.
    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI uri: String) {
        wordPrefixes[prefix, default: []].append(uri == WordPart.document.namespace)
    }

    func parser(_ parser: XMLParser, didEndMappingPrefix prefix: String) {
        _ = wordPrefixes[prefix]?.popLast()
        if wordPrefixes[prefix]?.isEmpty == true { wordPrefixes[prefix] = nil }
    }

    private func reject(_ parser: XMLParser) {
        if !failed {
            failed = true
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        elements += 1
        guard !failed, !Task.isCancelled, namespaceURI == part.namespace,
              stack.count < 12, elements <= 65_536, a.count <= 128 else { return reject(parser) }
        let parent = stack.last ?? ""
        stack.append(name)
        switch part {
        case .types:
            if parent.isEmpty && name == "Types" { return }
            guard parent == "Types", name == "Override" || name == "Default" else { return reject(parser) }
            if a["PartName"] == "/word/document.xml" {
                guard !foundPart, name == "Override",
                      a["ContentType"] == "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
                else { return reject(parser) }
                foundPart = true
            }
        case .relationships:
            if parent.isEmpty && name == "Relationships" { return }
            guard parent == "Relationships", name == "Relationship", a["TargetMode"] != "External" else { return reject(parser) }
            if a["Type"] == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" {
                guard !foundPart, a["Target"] == "word/document.xml" || a["Target"] == "/word/document.xml"
                else { return reject(parser) }
                foundPart = true
            }
        case .document:
            func attribute(_ local: String) -> String? {
                let suffix = ":" + local
                for (key, value) in a where key.hasSuffix(suffix) {
                    let prefix = String(key.dropLast(suffix.count))
                    if wordPrefixes[prefix]?.last == true { return value }
                }
                return nil
            }
            // Only direct text runs. Unknown children (including images, fields,
            // links, headers, footers, tables and revisions) must never disappear.
            switch (parent, name) {
            case ("", "document"), ("document", "body"), ("p", "pPr"), ("r", "t"): break
            case ("body", "p"):
                guard !section, runs.count < 16_384 else { return reject(parser) }
                if paragraph {
                    guard countText("\n") else { return reject(parser) }
                    if runs.isEmpty { runs.append(.init()) }
                    runs[runs.count - 1].text.append("\n")
                }
                paragraph = true
            case ("p", "r"): current = .init()
            case ("r", "rPr") where current.text.isEmpty: break
            case ("r", "tab"): append("\t", parser)
            case ("r", "br") where attribute("type") == nil || attribute("type") == "textWrapping", ("r", "cr"):
                append("\n", parser)
            case ("rPr", "b"), ("rPr", "i"):
                let value = attribute("val") ?? "true"
                guard ["true", "false", "1", "0", "on", "off"].contains(value) else { return reject(parser) }
                let enabled = ["true", "1", "on"].contains(value)
                if name == "b" { current.bold = enabled } else { current.italic = enabled }
            case ("rPr", "sz"):
                guard let size = Int(attribute("val") ?? ""), (2...288).contains(size) else { return reject(parser) }
                current.pointSize = Double(size) / 2
            case ("rPr", "rFonts"):
                guard attribute("ascii") == "Times New Roman", a.values.allSatisfy({ $0 == "Times New Roman" })
                else { return reject(parser) }
            case ("body", "sectPr") where !section: section = true
            case ("sectPr", "pgSz") where attribute("w") == "12240" && attribute("h") == "15840": break
            case ("sectPr", "pgMar"):
                guard ["top", "bottom", "left", "right"].allSatisfy({ attribute($0) == "1440" })
                else { return reject(parser) }
            default: reject(parser)
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard !failed, stack.popLast() == name else { return reject(parser) }
        if part == .document, name == "r", !current.text.isEmpty {
            guard runs.count < 16_384 else { return reject(parser) }
            runs.append(current)
            if !current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { foundPart = true }
            current = .init()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if part == .document && stack.last == "t" {
            append(string, parser)
        } else if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reject(parser)
        }
    }

    private func countText(_ string: String) -> Bool {
        textBytes += string.utf8.count
        return textBytes <= 256 * 1024
    }

    private func append(_ string: String, _ parser: XMLParser) {
        guard countText(string), !string.contains("\u{fffc}") else { return reject(parser) }
        current.text.append(string)
    }
}
