import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The supported .4sc and .4ss variants. Embedded PDFs remain opaque
/// bytes for the PDF reader to validate. No archive value is a destination URL.
struct ForScoreShare: Sendable, Equatable {
    enum Format: Sendable { case score, editable, mostCompatible, includeScores }

    struct Entry: Sendable, Equatable {
        let title: String
        let filename: String? // nil for placeholders
        let identifier: UUID? // occurrence identifier in archived setlists
        let pdfData: Data?
        let metadata: ForScoreMetadata?
        var annotations = Annotations()
    }

    /// Shares carry a single transparent PNG per page, separate from the
    /// embedded PDF and the editable text objects. Page keys are one-based.
    struct Annotations: Sendable, Equatable {
        private(set) var images: [Int: Data] = [:]
        private(set) var texts: [Int: [ForScoreTextAnnotation]] = [:]
        private(set) var buttons: [ForScoreButton] = []
        fileprivate var byteCount = 0

        fileprivate static func extract(from fields: inout [String: PlistValue], filename: String) throws -> Self {
            var result = Self()
            result.buttons = try ForScoreButton.extract(from: &fields, filename: filename, bytes: &result.byteCount)
            let prefix = filename + "|"
            var remainingTexts = maxEntries
            for (key, value) in fields where key.hasPrefix(prefix) {
                let field = key.dropFirst(prefix.count)
                guard let suffix = [".png", "|textAnnotations", "|croppedLandscape"]
                    .first(where: { field.hasSuffix($0) }) else { continue }
                let number = field.dropLast(suffix.count)
                guard let page = Int(number), page > 0, String(page) == number else { throw invalid }
                if suffix == "|croppedLandscape" {
                    // Uncrop leaves this flag behind. Never discard an active crop.
                    guard value == .int(0) else { throw invalid }
                } else if suffix == ".png" {
                    guard let image = value.data, isPageImage(image) else { throw invalid }
                    result.images[page] = image
                    result.byteCount += image.count
                } else {
                    guard let items = value.array, items.count <= remainingTexts else { throw invalid }
                    remainingTexts -= items.count
                    let texts = try items.map(parseText)
                    result.texts[page] = texts
                    result.byteCount += texts.reduce(0) { $0 + $1.text.utf8.count }
                }
                guard result.byteCount <= maxBytes else { throw invalid }
                fields.removeValue(forKey: key)
            }
            return result
        }

        // Bound allocation before ImageIO fully decodes the page at import.
        private static func isPageImage(_ bytes: Data) -> Bool {
            guard bytes.count >= 45,
                  bytes.starts(with: [137,80,78,71,13,10,26,10, 0,0,0,13, 73,72,68,82]),
                  bytes.suffix(12).elementsEqual([0,0,0,0, 73,69,78,68, 174,66,96,130]) else { return false }
            let width = bytes.dropFirst(16).prefix(4).reduce(0) { $0 * 256 + Int($1) }
            let height = bytes.dropFirst(20).prefix(4).reduce(0) { $0 * 256 + Int($1) }
            return (1...8192).contains(width) && (1...8192).contains(height) && width * height <= 16_777_216
        }

        private static func parseText(_ value: PlistValue) throws -> ForScoreTextAnnotation {
            guard let fields = value.dict, fields.keys.allSatisfy({
                ["text", "origin.x", "origin.y", "size.x", "size.y", "fontSize", "fontColor", "fontFace",
                 "fontWeight", "layerID", "layerVisible", "kRecoverableDestination"].contains($0)
            }), let text = ForScoreLibrary.textAnnotation(value),
                (-1...2).contains(text.originX), (-1...2).contains(text.originY),
                fields["size.x"]?.double.map({ (0...8192).contains($0) }) ?? false,
                fields["size.y"]?.double.map({ (0...8192).contains($0) }) ?? false,
                fields["fontSize"]?.double.map({ $0 > 0 && $0 <= 1024 }) ?? false,
                fields["fontColor"]?.string != nil,
                fields["fontFace"] == .string("Helvetica"), fields["fontWeight"] == .int(0),
                fields["layerVisible"] == .int(1) || fields["layerVisible"] == .bool(true),
                text.layerID.flatMap(UUID.init(uuidString:)) != nil,
                fields["kRecoverableDestination"].map({ $0.double != nil }) ?? true
            else { throw invalid }
            return text
        }
    }

    let format: Format
    let title: String? // Archived setlists do not contain their name.
    let entries: [Entry]

    // Keep the validation boundary intact for callers that publish files.
    fileprivate init(format: Format, title: String?, entries: [Entry]) {
        self.format = format
        self.title = title
        self.entries = entries
    }

    static let maxBytes = 64 * 1024 * 1024
    private static let maxValues = 200_000
    static let maxEntries = 10_000
    fileprivate static let invalid = PlistError(message: "Invalid or unsupported forScore share.")

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw PlistError(message: "Share too large.") }
        guard Gzip.isGzip(data) else { return try EditableSetlist().parse(data) }
        let unpacked = try Gzip.decompress(data, limit: maxBytes)
        let plist = try BinaryPlist.parse(unpacked, maxObjects: maxValues, maxStringBytes: ForScoreMetadata.maxTextBytes)
        guard let fields = plist.dict else { throw invalid }
        if fields["$archiver"] != nil { return try setlist(plist, fields) }
        guard let key = fields.keys.first(where: { $0.hasSuffix("|title") }),
              let title = fields[key]?.string else { throw invalid }
        let path = String(key.dropLast("|title".count))
        let score = try entry(title: title, filename: path, file: plist)
        return Self(format: .score, title: title, entries: [score])
    }

    private static func setlist(_ plist: PlistValue, _ fields: [String: PlistValue]) throws -> Self {
        guard fields.count == 4, fields["$archiver"]?.string == "NSKeyedArchiver", case .int(100_000)? = fields["$version"],
              let top = fields["$top"]?.dict, Set(top.keys).isSubset(of: ["setlist", "files"]),
              let objects = fields["$objects"]?.array else { throw invalid }
        // Only the array and dictionary records observed in these shares are supported.
        for value in objects {
            guard let object = value.dict, object["$classname"] == nil else { continue }
            guard case .uid(let ref)? = object["$class"], objects.indices.contains(ref),
                  let name = objects[ref].dict?["$classname"]?.string, object["NS.objects"]?.array != nil else {
                throw invalid
            }
            if object["NS.keys"]?.array != nil {
                guard object.count == 3, name == "NSDictionary" || name == "NSMutableDictionary" else { throw invalid }
            } else {
                guard object.count == 2, name == "NSArray" || name == "NSMutableArray" else { throw invalid }
            }
        }
        func rows(_ key: String) throws -> [PlistValue] {
            let graph = try KeyedArchive(plist, key: key, maxValues: maxValues)
            guard let values = graph.root.array, values.count <= maxEntries else { throw invalid }
            return values
        }
        let items = try rows("setlist")
        let files = try top["files"].map { _ in try rows("files") }
        if let files, files.count != items.count { throw invalid }
        var identifiers = Set<UUID>()
        var entries: [Entry] = []
        var remainingBytes = maxBytes
        for (index, item) in items.enumerated() {
            guard let row = item.dict, let title = row["Title"]?.string, let path = row["FilePath"]?.string,
                  let id = row["Identifier"]?.string.flatMap(UUID.init(uuidString:)),
                  identifiers.insert(id).inserted else { throw invalid }
            let placeholder = row["Placeholder"] != nil
            if placeholder {
                guard case .int(1)? = row["Placeholder"], UUID(uuidString: path) != nil else { throw invalid }
            }
            guard row.count == (placeholder ? 4 : 3) else { throw invalid }
            let parsed = try entry(title: title, filename: path, id: id, file: files?[index], placeholder: placeholder)
            // Multiple rows can point at the same data object.
            remainingBytes -= (parsed.pdfData?.count ?? 0) + parsed.annotations.byteCount
            guard remainingBytes >= 0 else { throw invalid }
            entries.append(parsed)
        }
        return Self(format: files == nil ? .mostCompatible : .includeScores, title: nil, entries: entries)
    }

    /// Validate both standalone and embedded files against their own path.
    /// List-only formats omit files. Validate every supplied file, including placeholders.
    fileprivate static func entry(title: String, filename: String?, id: UUID? = nil,
                                  file: PlistValue? = nil, placeholder: Bool = false) throws -> Entry {
        guard !title.isEmpty, title.utf8.count <= 4096 else { throw invalid }
        if let filename, !placeholder {
            guard filename.utf8.count <= 255, filename.count > 4, !filename.hasPrefix("."), filename.lowercased().hasSuffix(".pdf"),
                  filename.rangeOfCharacter(from: .controlCharacters) == nil,
                  filename.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:")) == nil else { throw invalid }
        }
        var pdf: Data?
        var metadata: ForScoreMetadata?
        var annotations = Annotations()
        if let file {
            guard let filename, var fields = file.dict, fields[filename + "|title"]?.string == title,
                  let bytes = fields["pdfData"]?.data else { throw invalid }
            if placeholder {
                guard bytes.isEmpty, fields.count == 2 else { throw invalid }
            } else {
                guard bytes.starts(with: "%PDF-".utf8) else { throw invalid }
                pdf = bytes
                annotations = try Annotations.extract(from: &fields, filename: filename)
                if fields.count > 2 { metadata = try ForScoreMetadata(share: fields, filename: filename) }
            }
        }
        return Entry(title: title, filename: placeholder ? nil : filename, identifier: id,
                     pdfData: pdf, metadata: metadata, annotations: annotations)
    }
}

private final class EditableSetlist: NSObject, XMLParserDelegate {
    private var title: String?
    private var entries: [ForScoreShare.Entry] = []
    private var depth = 0

    func parse(_ data: Data) throws -> ForScoreShare {
        let declaration = #"<?xml version="1.0" encoding="UTF-8" ?>"#
        guard data.count <= 4 * 1024 * 1024, !data.contains(0),
              data.starts(with: declaration.utf8) || data.starts(with: "<forScore".utf8),
              data.range(of: Data("<!".utf8)) == nil, let text = String(data: data, encoding: .utf8) else {
            throw ForScoreShare.invalid
        }
        // forScore writes literal "Cue & Pause" in its own editable placeholder.
        let xml = text.replacingOccurrences(of: "& ", with: "&amp; ")
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil, depth == 0, let title else { throw ForScoreShare.invalid }
        return ForScoreShare(format: .editable, title: title, entries: entries)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        defer { depth += 1 }
        if depth == 0, title == nil, name == "forScore", attributes.count == 3,
           attributes["kind"] == "setlist", attributes["version"] == "1.0",
           let name = attributes["title"], !name.isEmpty, name.utf8.count <= 4096 {
            title = name
            return
        }
        guard depth == 1, entries.count < ForScoreShare.maxEntries,
              let title = attributes["title"],
              (name == "score" && attributes.count == 2 && attributes["path"] != nil)
                || (name == "placeholder" && attributes.count == 1),
              let item = try? ForScoreShare.entry(title: title, filename: attributes["path"]) else {
            parser.abortParsing()
            return
        }
        entries.append(item)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !string.allSatisfy(\.isWhitespace) { parser.abortParsing() }
    }
}
