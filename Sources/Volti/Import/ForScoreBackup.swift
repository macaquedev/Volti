import Foundation

struct ForScoreTextAnnotation: Sendable, Equatable {
    var text: String
    var originX: Double
    var originY: Double
    var width: Double
    var height: Double
    var fontSize: Double
    var colourName: String
    var layerID: String?
}

struct ForScoreLayer: Sendable {
    var name: String
    var layerID: String?
    var isVisible: Bool
    var png: Data?
}

struct ForScoreScoreRecord: Sendable {
    var title: String?
    var added: Date?
    var fields: [String: PlistValue] = [:]
}

struct ForScoreSetlistEntry: Sendable, Equatable {
    var title: String
    var filename: String? // nil for explicit placeholders
}

struct ForScoreSetlist: Sendable {
    var name: String
    var entries: [ForScoreSetlistEntry]

    /// Both backup and share imports keep every occurrence. Only unresolved
    /// filenames are missing scores. Named pauses are intentional placeholders.
    func resolve(scoreIDs: [String: Int64]) -> (items: [(scoreID: Int64?, placeholderTitle: String?)], missing: [String]) {
        var missing: [String] = []
        let items = entries.map { entry -> (Int64?, String?) in
            if let name = entry.filename {
                if let id = scoreIDs[name] { return (id, nil) }
                missing.append(name)
            }
            return (nil, entry.title)
        }
        return (items, missing)
    }
}

struct ForScoreLibrary: Sendable {
    var scores: [String: ForScoreScoreRecord] = [:]
    var textAnnotations: [String: [Int: [ForScoreTextAnnotation]]] = [:]
    var invalidTextScores = Set<String>()
    var setlists: [ForScoreSetlist] = []
    var systemKeyCount = 0
    var hasCustomStamps = false

    private static let setlistPrefix = "&SET;"
    private static let systemPrefix = "&SYS;"
    private static let textKey = "textAnnotations"

    init(plist: PlistValue) throws {
        guard let root = plist.dict else { throw PlistError(message: "library is not a dictionary") }
        var setlistsByKey: [String: ForScoreSetlist] = [:]
        for (key, value) in root {
            if key.hasPrefix(Self.systemPrefix) {
                systemKeyCount += 1
            } else if key.hasPrefix("stamps"), key.hasSuffix(".plist") {
                hasCustomStamps = true
            } else if key.hasPrefix(Self.setlistPrefix) {
                let name = String(key.dropFirst(Self.setlistPrefix.count))
                let entries = (value.array ?? []).compactMap { item -> ForScoreSetlistEntry? in
                    guard let filename = item.dict?["FilePath"]?.string else { return nil }
                    return ForScoreSetlistEntry(title: item.dict?["Title"]?.string ?? filename, filename: filename)
                }
                setlistsByKey[key] = ForScoreSetlist(name: name, entries: entries)
            } else {
                absorbScoreKey(key, value)
            }
        }
        let order = (root["&SYS;setlists"]?.array ?? []).compactMap(\.string)
        let ordered = order.compactMap { setlistsByKey.removeValue(forKey: $0) }
        setlists = ordered + setlistsByKey.values.sorted { $0.name < $1.name }
    }

    private mutating func absorbScoreKey(_ key: String, _ value: PlistValue) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return }
        let field = parts[parts.count - 1]
        if field == Self.textKey, parts.count >= 3 {
            let filename = parts.dropLast(2).joined(separator: "|")
            let annotations = (value.array ?? []).compactMap(Self.textAnnotation)
            guard let page = Int(parts[parts.count - 2]), page > 0, annotations.count == value.array?.count,
                  annotations.isEmpty || textAnnotations[filename]?[page] == nil else {
                invalidTextScores.insert(filename)
                return
            }
            if !annotations.isEmpty { textAnnotations[filename, default: [:]][page] = annotations }
            return
        }
        let filename = parts.dropLast().joined(separator: "|")
        var record = scores[filename] ?? ForScoreScoreRecord()
        switch field {
        case "title": record.title = value.string
        case "added": record.added = value.date
        default: record.fields[field] = value
        }
        scores[filename] = record
    }

    static func textAnnotation(_ value: PlistValue) -> ForScoreTextAnnotation? {
        guard let dict = value.dict, let text = dict["text"]?.string,
              let originX = dict["origin.x"]?.double, let originY = dict["origin.y"]?.double
        else { return nil }
        return ForScoreTextAnnotation(
            text: text, originX: originX, originY: originY,
            width: dict["size.x"]?.double ?? 0, height: dict["size.y"]?.double ?? 0,
            fontSize: dict["fontSize"]?.double ?? 16, colourName: dict["fontColor"]?.string ?? "Black",
            layerID: dict["layerID"]?.string)
    }
}

/// A forScore `.4sb` backup: a flat sequence of named, gzip-compressed entries.
struct ForScoreBackup: Sendable {
    struct Entry: Sendable {
        let name: String
        let range: Range<Int>
    }

    struct PageDrawing: Sendable {
        let filename: String
        let page: Int
        var png: Entry?
        var layerArchive: Entry?
    }

    static let layerArchiveName = "forScore"

    private static let signature = Array("<--4SBV02-->".utf8)
    private static let headerFieldWidth = 16

    let data: Data
    let entries: [Entry]

    init(data: Data) throws {
        guard data.starts(with: Self.signature) else { throw PlistError(message: "not a forScore backup (V02)") }
        var parsed: [Entry] = []
        var position = Self.signature.count
        let width = Self.headerFieldWidth
        while position < data.count {
            guard position + 2 * width <= data.count,
                  let nameLength = Self.decimal(data, position, width),
                  let dataLength = Self.decimal(data, position + width, width),
                  position + 2 * width + nameLength + dataLength <= data.count
            else { throw PlistError(message: "corrupt backup entry at byte \(position)") }
            let nameStart = position + 2 * width
            let name = String(decoding: data[nameStart..<nameStart + nameLength], as: UTF8.self)
            let dataStart = nameStart + nameLength
            parsed.append(Entry(name: name, range: dataStart..<dataStart + dataLength))
            position = dataStart + dataLength
        }
        self.data = data
        entries = parsed
    }

    func payload(of entry: Entry) throws -> Data {
        try Gzip.decompressFully(data.subdata(in: entry.range))
    }

    func library() throws -> ForScoreLibrary {
        guard let entry = entries.first(where: { $0.name.hasSuffix(".4sb") }) else {
            throw PlistError(message: "backup has no library entry")
        }
        let raw = try payload(of: entry)
        if raw.starts(with: Array("bplist00".utf8)) {
            return try ForScoreLibrary(plist: BinaryPlist.parse(raw))
        }
        let object = try PropertyListSerialization.propertyList(from: raw, format: nil)
        return try ForScoreLibrary(plist: Self.convert(object))
    }

    /// Drawing entries grouped by score filename, sorted by page.
    func pageDrawings() throws -> [String: [PageDrawing]] {
        var grouped: [String: [Int: PageDrawing]] = [:]
        for entry in entries {
            let isArchive = entry.name.hasSuffix(".4se")
            guard isArchive || entry.name.hasSuffix(".png"), let bar = entry.name.lastIndex(of: "|") else { continue }
            let filename = String(entry.name[..<bar])
            let pageText = entry.name[entry.name.index(after: bar)...].dropLast(4)
            // The importer replaces a score's prior imported layers as a unit.
            // Never pass on a partial set after dropping an unreadable page.
            guard let page = Int(pageText), page >= 1 else {
                guard filename.lowercased().hasSuffix(".pdf") else { continue }
                throw PlistError(message: "Invalid annotation page in \(entry.name).")
            }
            var drawing = grouped[filename]?[page] ?? PageDrawing(filename: filename, page: page)
            guard (isArchive ? drawing.layerArchive : drawing.png) == nil else {
                throw PlistError(message: "Duplicate annotation entry for \(filename), page \(page).")
            }
            if isArchive { drawing.layerArchive = entry } else { drawing.png = entry }
            grouped[filename, default: [:]][page] = drawing
        }
        return grouped.mapValues { $0.values.sorted { $0.page < $1.page } }
    }

    /// Layers of one page, bottom first. A page without a `.4se` yields its flattened PNG as one layer.
    func layers(of drawing: PageDrawing) throws -> [ForScoreLayer] {
        if let archive = drawing.layerArchive {
            return try Self.layers(inArchive: payload(of: archive))
        }
        guard let png = drawing.png else { return [] }
        return [Self.flatLayer(try payload(of: png))]
    }

    static func flatLayer(_ png: Data) -> ForScoreLayer {
        ForScoreLayer(name: layerArchiveName, layerID: nil, isVisible: true, png: png)
    }

    static func layers(inArchive data: Data) throws -> [ForScoreLayer] {
        let graph = try KeyedArchive(BinaryPlist.parse(data))
        guard let root = graph.root.dict, let items = root["layers"]?.array,
              items.allSatisfy({ $0.dict != nil }) else { throw PlistError(message: "Invalid layer archive.") }
        return try items
            .compactMap(\.dict)
            .sorted { ($0["number"]?.int ?? 0) < ($1["number"]?.int ?? 0) }
            .enumerated()
            .map { index, layer in
                let png = layer["image"]?.dict?["UIImageData"]?.data
                if let image = layer["image"], image != .string(""), png == nil {
                    throw PlistError(message: "Unreadable layer image.")
                }
                return ForScoreLayer(
                    name: layer["name"]?.string ?? "Layer \(index + 1)",
                    layerID: layer["layerID"]?.string,
                    isVisible: layer["isVisible"]?.bool ?? true,
                    png: png)
            }
    }

    private static func convert(_ object: Any) throws -> PlistValue {
        switch object {
        case let value as String: return .string(value)
        case let value as Date: return .date(value)
        case let value as Data: return .data(value)
        case let value as [Any]: return .array(try value.map(convert))
        case let value as [String: Any]: return .dict(try value.mapValues(convert))
        case let value as NSNumber:
            return ["d", "f"].contains(String(cString: value.objCType)) ? .real(value.doubleValue) : .int(value.int64Value)
        default: throw PlistError(message: "unsupported library value")
        }
    }

    private static func decimal(_ data: Data, _ start: Int, _ count: Int) -> Int? {
        let text = String(decoding: data[start..<start + count], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        guard let value = Int(text), value >= 0 else { return nil }
        return value
    }
}

/// Resolves an NSKeyedArchiver object graph into plain values: dictionaries and arrays are
/// rebuilt from `NS.keys`/`NS.objects`, other objects (such as `UIImage`) become dictionaries of
/// their encoded keys. Nothing is instantiated.
struct KeyedArchive {
    let root: PlistValue

    private static let maxDepth = 32

    init(_ plist: PlistValue, key: String = "root", maxValues: Int = .max) throws {
        guard let archive = plist.dict, let objects = archive["$objects"]?.array,
              case .uid(let rootIndex)? = archive["$top"]?.dict?[key]
        else { throw PlistError(message: "not a keyed archive") }
        var remaining = maxValues
        root = try Self.resolve(.uid(rootIndex), in: objects, depth: 0, remaining: &remaining)
    }

    private static func resolve(_ value: PlistValue, in objects: [PlistValue], depth: Int,
                                remaining: inout Int) throws -> PlistValue {
        guard depth < maxDepth, remaining > 0 else { throw PlistError(message: "keyed archive too complex") }
        remaining -= 1
        func next(_ child: PlistValue) throws -> PlistValue {
            try resolve(child, in: objects, depth: depth + 1, remaining: &remaining)
        }
        func array(_ items: [PlistValue]) throws -> PlistValue {
            var values: [PlistValue] = []
            for item in items { values.append(try next(item)) }
            return .array(values)
        }
        switch value {
        case .uid(let index):
            guard objects.indices.contains(index) else { throw PlistError(message: "bad keyed archive reference") }
            if index == 0, case .string("$null") = objects[index] { return .string("") }
            return try next(objects[index])
        case .array(let items):
            return try array(items)
        case .dict(let dict):
            if let keys = dict["NS.keys"]?.array {
                guard let values = dict["NS.objects"]?.array, keys.count == values.count else {
                    throw PlistError(message: "bad keyed archive dictionary")
                }
                var map: [String: PlistValue] = [:]
                for (key, item) in zip(keys, values) {
                    guard let name = try next(key).string, map[name] == nil else {
                        throw PlistError(message: "bad keyed archive key")
                    }
                    map[name] = try next(item)
                }
                return .dict(map)
            }
            if let items = dict["NS.objects"]?.array { return try array(items) }
            if let bytes = dict["NS.data"] { return bytes }
            var map: [String: PlistValue] = [:]
            for (key, item) in dict where key != "$class" { map[key] = try next(item) }
            return .dict(map)
        default:
            return value
        }
    }
}
