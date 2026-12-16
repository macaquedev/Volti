import Foundation

struct PDFStream: Sendable {
    var dictionary: PDFDictionary
    var data: Data
}

struct PDFPageEntry: Sendable {
    let reference: PDFReference
    let dictionary: PDFDictionary
    let geometry: PDFPageGeometry
}

/// Read-only access to an existing PDF: cross-reference sections (tables and streams, through
/// `/Prev` and `/XRefStm`), object streams, the trailer and the page tree.
final class PDFFile {
    enum Entry {
        case offset(Int, generation: Int)
        case compressed(stream: Int, index: Int)
    }

    let bytes: [UInt8]
    private(set) var entries: [Int: Entry] = [:]
    private(set) var trailer = PDFDictionary()
    private(set) var lastXRefOffset = 0
    private(set) var usesXRefStreams = false
    private var objectStreams: [Int: (offsets: [Int: Int], lexer: PDFLexer)] = [:]
    private var resolving: Set<Int> = []
    private(set) var security: PDFSecurity?
    /// Why the file cannot be read or written, when it is encrypted in a way we cannot open.
    private(set) var encryptionProblem: String?
    private var encryptionNumber: Int?

    init(bytes: [UInt8]) throws {
        self.bytes = bytes
        guard bytes.count > 32, bytes.starts(with: Array("%PDF-".utf8)) || Self.headerOffset(bytes) != nil else {
            throw PDFError("not a PDF")
        }
        let tailStart = max(0, bytes.count - 2048)
        guard let marker = Self.lastOccurrence(of: Array("startxref".utf8), in: bytes, from: tailStart) else {
            throw PDFError("no startxref")
        }
        var lexer = PDFLexer(bytes: bytes, position: marker + 9)
        lexer.skipWhitespace()
        guard let offset = try lexer.parseValue().integer, offset > 0, offset < bytes.count else {
            throw PDFError("bad startxref")
        }
        lastXRefOffset = offset
        var visited: Set<Int> = []
        try loadXRef(at: offset, visited: &visited, isNewest: true)
        guard trailer["Root"]?.reference != nil else { throw PDFError("trailer has no /Root") }
        if let encrypt = trailer["Encrypt"] {
            encryptionNumber = encrypt.reference?.number
            do {
                guard let dictionary = resolve(encrypt).dictionary else { throw PDFError("missing encryption dictionary") }
                let firstID = trailer["ID"]?.array?.first?.stringData ?? Data()
                let opened = try PDFSecurity(dictionary: dictionary, firstID: firstID)
                security = opened
                if !opened.allowsAnnotations { encryptionProblem = "the PDF's permissions do not allow annotations" }
            } catch {
                encryptionProblem = error.localizedDescription
            }
        }
    }

    convenience init(url: URL) throws {
        try self.init(bytes: [UInt8](try Data(contentsOf: url, options: .alwaysMapped)))
    }

    var isEncrypted: Bool { trailer["Encrypt"] != nil }

    private func decrypted(_ value: PDFValue, _ reference: PDFReference) -> PDFValue {
        guard let security, reference.number != encryptionNumber else { return value }
        return PDFSecurity.mapStrings(value) { security.decrypt($0, reference: reference, isStream: false) }
    }

    /// The newer of the header's version and the catalog's `/Version`.
    var version: Double {
        let header = PDFLexer(bytes: bytes).find(Array("%PDF-".utf8), from: 0, limit: 1024).flatMap { start -> Double? in
            let digits = bytes[(start + 5)..<min(bytes.count, start + 8)]
            return Double(String(decoding: digits, as: UTF8.self))
        } ?? 1.4
        let declared = catalog["Version"]?.name.flatMap(Double.init) ?? 0
        return max(header, declared)
    }

    var size: Int { max(trailer["Size"]?.integer ?? 0, (entries.keys.max() ?? 0) + 1) }

    private static func headerOffset(_ bytes: [UInt8]) -> Int? {
        PDFLexer(bytes: bytes).find(Array("%PDF-".utf8), from: 0, limit: 1024)
    }

    private static func lastOccurrence(of needle: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
        var index = bytes.count - needle.count
        while index >= start {
            if bytes[index] == needle[0], bytes[index..<index + needle.count].elementsEqual(needle) { return index }
            index -= 1
        }
        return nil
    }

    // MARK: Cross-reference sections

    private func loadXRef(at offset: Int, visited: inout Set<Int>, isNewest: Bool) throws {
        guard visited.insert(offset).inserted, visited.count < 512 else { return }
        var lexer = PDFLexer(bytes: bytes, position: offset)
        lexer.skipWhitespace()
        let section: PDFDictionary
        if lexer.peekKeyword() == "xref" {
            section = try readTable(&lexer)
            if let stream = section["XRefStm"]?.integer, stream > 0, stream < bytes.count {
                try? loadXRef(at: stream, visited: &visited, isNewest: false)
            }
        } else {
            section = try readXRefStream(at: lexer.position)
            if isNewest { usesXRefStreams = true }
        }
        for (key, value) in section.entries where trailer[key] == nil && !["Prev", "XRefStm", "Index", "W", "Filter", "DecodeParms", "Length", "Type"].contains(key) {
            trailer[key] = value
        }
        if let previous = section["Prev"]?.integer, previous > 0, previous < bytes.count {
            try loadXRef(at: previous, visited: &visited, isNewest: false)
        }
    }

    private func readTable(_ lexer: inout PDFLexer) throws -> PDFDictionary {
        _ = lexer.keyword()
        while true {
            lexer.skipWhitespace()
            if lexer.peekKeyword() == "trailer" {
                _ = lexer.keyword()
                lexer.skipWhitespace()
                guard lexer.peek() == UInt8(ascii: "<") else { throw PDFError("bad trailer") }
                return try lexer.parseDictionary()
            }
            guard let start = try lexer.parseValue().integer, let count = try lexer.parseValue().integer,
                  start >= 0, count >= 0, count < 10_000_000 else { throw PDFError("bad xref subsection") }
            for number in start..<start + count {
                lexer.skipWhitespace()
                guard let offset = Int(lexer.keyword()) else { throw PDFError("bad xref entry") }
                lexer.skipWhitespace()
                guard let generation = Int(lexer.keyword()) else { throw PDFError("bad xref entry") }
                lexer.skipWhitespace()
                let type = lexer.keyword()
                guard entries[number] == nil else { continue }
                if type == "n", offset > 0 {
                    entries[number] = .offset(offset, generation: generation)
                } else if type == "n" || type == "f" {
                    entries[number] = .offset(0, generation: -1)
                } else {
                    throw PDFError("bad xref entry type")
                }
            }
        }
    }

    private func readXRefStream(at offset: Int) throws -> PDFDictionary {
        let stream = try streamObject(at: offset)
        guard stream.dictionary["Type"]?.name == "XRef" else { throw PDFError("startxref does not point at a cross-reference section") }
        let data = [UInt8](try decode(stream))
        guard let widths = stream.dictionary["W"]?.array?.compactMap(\.integer), widths.count == 3,
              widths.allSatisfy({ (0...8).contains($0) }) else { throw PDFError("bad /W") }
        let rowLength = widths.reduce(0, +)
        guard rowLength > 0 else { throw PDFError("bad /W") }
        var ranges: [(Int, Int)] = []
        if let index = stream.dictionary["Index"]?.array?.compactMap(\.integer), index.count % 2 == 0 {
            ranges = stride(from: 0, to: index.count, by: 2).map { (index[$0], index[$0 + 1]) }
        } else {
            ranges = [(0, stream.dictionary["Size"]?.integer ?? 0)]
        }
        var row = 0
        func field(_ start: Int, _ width: Int) -> Int {
            var value = 0
            for byte in data[start..<start + width] { value = value << 8 | Int(byte) }
            return value
        }
        for (start, count) in ranges where start >= 0 && count >= 0 {
            for number in start..<start + count {
                let base = row * rowLength
                row += 1
                guard base + rowLength <= data.count else { break }
                let type = widths[0] == 0 ? 1 : field(base, widths[0])
                let second = field(base + widths[0], widths[1])
                let third = field(base + widths[0] + widths[1], widths[2])
                guard entries[number] == nil else { continue }
                switch type {
                case 1: entries[number] = .offset(second, generation: third)
                case 2: entries[number] = .compressed(stream: second, index: third)
                default: entries[number] = .offset(0, generation: -1)
                }
            }
        }
        return stream.dictionary
    }

    // MARK: Objects

    func object(_ reference: PDFReference) -> PDFValue {
        (try? fetch(reference))?.value ?? .null
    }

    func resolve(_ value: PDFValue?) -> PDFValue {
        guard let value else { return .null }
        if case .reference(let reference) = value { return object(reference) }
        return value
    }

    /// Copy a reachable object only after verifying its identity. Reading a
    /// stream directly at a stale offset could include an excluded page instead.
    func fetch(_ reference: PDFReference, includingStream: Bool = false) throws -> (value: PDFValue, stream: PDFStream?) {
        let number = reference.number
        guard resolving.insert(number).inserted else { throw PDFError("reference cycle at object \(number)") }
        defer { resolving.remove(number) }
        switch entries[number] {
        case .offset(let offset, let generation)? where offset > 0 && generation == reference.generation:
            var lexer = PDFLexer(bytes: bytes, position: offset)
            if offset >= bytes.count || (try? lexer.parseObjectHeader()) != reference {
                guard let repaired = reconstructedOffsets[number] else { throw PDFError("xref offset for \(number) is wrong") }
                lexer.position = repaired
                guard try lexer.parseObjectHeader() == reference else { throw PDFError("wrong object at repaired offset") }
            }
            let value = decrypted(try lexer.parseValue(), reference)
            guard includingStream, let dictionary = value.dictionary, let start = lexer.streamDataStart() else {
                return (value, nil)
            }
            return (value, try streamData(at: start, dictionary: dictionary, header: reference))
        case .compressed(let stream, let index)? where reference.generation == 0:
            return (try compressedObject(number, in: stream, index: index), nil)
        default:
            return (.null, nil)
        }
    }

    /// Object offsets found by scanning for `n g obj`, for files whose cross-reference offsets are wrong.
    private lazy var reconstructedOffsets: [Int: Int] = {
        var offsets: [Int: Int] = [:]
        let lexer = PDFLexer(bytes: bytes)
        func isDigit(_ index: Int) -> Bool { index >= 0 && bytes[index] >= UInt8(ascii: "0") && bytes[index] <= UInt8(ascii: "9") }
        func isSpace(_ index: Int) -> Bool { index >= 0 && PDFLexer.isWhitespace(bytes[index]) }
        var search = 0
        while let found = lexer.find(Array("obj".utf8), from: search) {
            search = found + 3
            var index = found - 1
            guard isSpace(index) else { continue }
            while isSpace(index) { index -= 1 }
            guard isDigit(index) else { continue }
            while isDigit(index) { index -= 1 }
            guard isSpace(index) else { continue }
            while isSpace(index) { index -= 1 }
            guard isDigit(index) else { continue }
            while isDigit(index) { index -= 1 }
            var header = PDFLexer(bytes: bytes, position: index + 1)
            if let reference = try? header.parseObjectHeader() { offsets[reference.number] = index + 1 }
        }
        return offsets
    }()

    private func streamObject(at offset: Int) throws -> PDFStream {
        var lexer = PDFLexer(bytes: bytes, position: offset)
        let header = try lexer.parseObjectHeader()
        guard case .dictionary(let raw) = try lexer.parseValue() else { throw PDFError("stream without dictionary") }
        let dictionary = decrypted(.dictionary(raw), header).dictionary ?? raw
        guard let start = lexer.streamDataStart() else { throw PDFError("missing stream keyword") }
        return try streamData(at: start, dictionary: dictionary, header: header)
    }

    private func streamData(at start: Int, dictionary: PDFDictionary, header: PDFReference) throws -> PDFStream {
        var length = resolve(dictionary["Length"]).integer ?? -1
        if length < 0 || length > bytes.count - start || !endsStream(at: start + length) {
            guard let end = PDFLexer(bytes: bytes).find(Array("endstream".utf8), from: start) else { throw PDFError("unterminated stream") }
            length = end - start
            while length > 0, PDFLexer.isWhitespace(bytes[start + length - 1]) { length -= 1 }
        }
        var data = Data(bytes[start..<start + length])
        if let security, dictionary["Type"]?.name != "XRef", header.number != encryptionNumber {
            data = security.decrypt(data, reference: header, isStream: true)
        }
        return PDFStream(dictionary: dictionary, data: data)
    }

    private func endsStream(at position: Int) -> Bool {
        var lexer = PDFLexer(bytes: bytes, position: position)
        lexer.skipWhitespace()
        return lexer.peekKeyword() == "endstream"
    }

    private func compressedObject(_ number: Int, in streamNumber: Int, index: Int) throws -> PDFValue {
        if objectStreams[streamNumber] == nil {
            guard case .offset(_, let generation)? = entries[streamNumber],
                  let stream = try fetch(PDFReference(number: streamNumber, generation: generation), includingStream: true).stream
            else { throw PDFError("missing object stream") }
            let data = [UInt8](try decode(stream))
            guard let count = stream.dictionary["N"]?.integer, let first = stream.dictionary["First"]?.integer,
                  count >= 0, first >= 0, first <= data.count else { throw PDFError("bad object stream") }
            var lexer = PDFLexer(bytes: data)
            var offsets: [Int: Int] = [:]
            for _ in 0..<count {
                guard let objectNumber = try lexer.parseValue().integer, let relative = try lexer.parseValue().integer else { break }
                if offsets[objectNumber] == nil { offsets[objectNumber] = first + relative }
            }
            objectStreams[streamNumber] = (offsets, PDFLexer(bytes: data))
        }
        guard let cached = objectStreams[streamNumber], let start = cached.offsets[number] else {
            throw PDFError("object \(number) not in its object stream")
        }
        var lexer = cached.lexer
        lexer.position = start
        return try lexer.parseValue()
    }

    func decode(_ stream: PDFStream) throws -> Data {
        var filters: [String] = []
        switch resolve(stream.dictionary["Filter"]) {
        case .name(let name): filters = [name]
        case .array(let names): filters = names.compactMap { resolve($0).name }
        default: break
        }
        var parameters: [PDFDictionary?] = []
        switch resolve(stream.dictionary["DecodeParms"]) {
        case .dictionary(let dictionary): parameters = [dictionary]
        case .array(let items): parameters = items.map { resolve($0).dictionary }
        default: break
        }
        var data = [UInt8](stream.data)
        for (index, filter) in filters.enumerated() {
            guard filter == "FlateDecode" || filter == "Fl" else { throw PDFError("unsupported filter \(filter)") }
            data = try PDFFlate.inflate(data)
            if let parameters = index < parameters.count ? parameters[index] : nil {
                data = try PDFPredictor.decode(data, parameters: parameters)
            }
        }
        return Data(data)
    }

    // MARK: Document structure

    var catalogReference: PDFReference? { trailer["Root"]?.reference }

    var catalog: PDFDictionary { catalogReference.flatMap { object($0).dictionary } ?? PDFDictionary() }

    var info: PDFDictionary { resolve(trailer["Info"]).dictionary ?? PDFDictionary() }

    /// Read the catalog and its default layer configuration the same way for
    /// incremental exports and for new page trees. All entries may be indirect.
    var optionalContent: (properties: PDFDictionary, defaults: PDFDictionary, on: [PDFValue], off: [PDFValue]) {
        let properties = resolve(catalog["OCProperties"]).dictionary ?? PDFDictionary()
        let defaults = resolve(properties["D"]).dictionary ?? PDFDictionary()
        return (properties, defaults, resolve(defaults["ON"]).array ?? [], resolve(defaults["OFF"]).array ?? [])
    }

    func pages() throws -> [PDFPageEntry] {
        guard let root = catalog["Pages"]?.reference else { throw PDFError("catalog has no /Pages") }
        var pages: [PDFPageEntry] = []
        var visited: Set<Int> = []
        try collectPages(root, inherited: PDFDictionary(), into: &pages, visited: &visited)
        return pages
    }

    private func collectPages(_ reference: PDFReference, inherited: PDFDictionary, into pages: inout [PDFPageEntry], visited: inout Set<Int>) throws {
        guard visited.insert(reference.number).inserted, visited.count < 100_000 else { throw PDFError("page tree cycle") }
        guard let node = object(reference).dictionary else { throw PDFError("page tree node \(reference.number) is not a dictionary") }
        var inheritable = inherited
        for key in ["MediaBox", "CropBox", "Rotate", "Resources"] {
            if let entry = node[key], entry != .null { inheritable[key] = entry }
        }
        if let kids = resolve(node["Kids"]).array, node["Type"]?.name != "Page" {
            for kid in kids {
                guard let kidReference = kid.reference else { throw PDFError("direct page objects are not supported") }
                try collectPages(kidReference, inherited: inheritable, into: &pages, visited: &visited)
            }
        } else {
            let geometry = PDFPageGeometry(
                mediaBox: Self.rect(inheritable["MediaBox"].map { resolve($0) }),
                cropBox: Self.rect(inheritable["CropBox"].map { resolve($0) }),
                rotation: resolve(inheritable["Rotate"]).integer ?? 0)
            var leaf = node
            // Moving pages into a new tree must carry the inherited page attributes along.
            for (key, value) in inheritable.entries { leaf[key] = value }
            pages.append(PDFPageEntry(reference: reference, dictionary: leaf, geometry: geometry))
        }
    }

    private static func rect(_ value: PDFValue?) -> CGRect? {
        guard let numbers = value?.array?.compactMap(\.double), numbers.count == 4 else { return nil }
        return CGRect(x: min(numbers[0], numbers[2]), y: min(numbers[1], numbers[3]),
                      width: abs(numbers[2] - numbers[0]), height: abs(numbers[3] - numbers[1]))
    }
}

/// Maps Volti page space (`AnnotationSpace.width` wide, y down, as the page is displayed:
/// crop box, then rotation) to PDF default user space.
struct PDFPageGeometry: Sendable, Equatable {
    let box: CGRect
    let rotation: Int

    init(mediaBox: CGRect?, cropBox: CGRect?, rotation: Int) {
        let media = mediaBox ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let crop = cropBox.map { $0.intersection(media) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 } ?? media
        box = crop
        self.rotation = ((rotation % 360) + 360) % 360 / 90 * 90
    }

    var displayedSize: CGSize {
        rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    var scale: Double { displayedSize.width / AnnotationSpace.width }

    var pageSpaceHeight: Double { displayedSize.height / scale }

    /// `[a b c d e f]` such that user = (a·u + c·v + e, b·u + d·v + f) for page-space (u, v).
    var matrix: [Double] {
        let s = scale
        let x0 = box.minX, y0 = box.minY, w = box.width, h = box.height
        switch rotation {
        case 90: return [0, s, s, 0, x0, y0]
        case 180: return [-s, 0, 0, s, x0 + w, y0]
        case 270: return [0, -s, -s, 0, x0 + w, y0 + h]
        default: return [s, 0, 0, -s, x0, y0 + h]
        }
    }

    func user(_ point: CGPoint) -> CGPoint {
        let m = matrix
        return CGPoint(x: m[0] * point.x + m[2] * point.y + m[4], y: m[1] * point.x + m[3] * point.y + m[5])
    }

    func pageSpace(_ point: CGPoint) -> CGPoint {
        let m = matrix
        let determinant = m[0] * m[3] - m[1] * m[2]
        let x = point.x - m[4], y = point.y - m[5]
        return CGPoint(x: (m[3] * x - m[2] * y) / determinant, y: (m[0] * y - m[1] * x) / determinant)
    }

    func user(_ rect: CGRect) -> CGRect {
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)].map(user)
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

enum PDFFlate {
    static func inflate(_ data: [UInt8]) throws -> [UInt8] {
        guard data.count >= 2 else { return [] }
        let hasHeader = data[0] & 0x0F == 8 && (UInt16(data[0]) << 8 | UInt16(data[1])) % 31 == 0
        return try Inflate.run(data, from: hasHeader ? 2 : 0, to: data.count, expectedSize: 1 << 28)
    }

    /// A valid zlib stream of stored blocks, for builds without a compressor.
    static func stored(_ data: Data) -> Data {
        var output = Data([0x78, 0x01])
        var index = data.startIndex
        repeat {
            let length = min(65_535, data.endIndex - index)
            let isFinal = index + length == data.endIndex
            output.append(isFinal ? 1 : 0)
            output.append(contentsOf: [UInt8(length & 0xFF), UInt8(length >> 8), UInt8(~length & 0xFF), UInt8((~length >> 8) & 0xFF)])
            output.append(data[index..<index + length])
            index += length
        } while index < data.endIndex
        output.append(contentsOf: adler32BigEndian(data))
        return output
    }

    static func adler32BigEndian(_ data: Data) -> [UInt8] {
        var a: UInt32 = 1, b: UInt32 = 0
        var index = data.startIndex
        while index < data.endIndex {
            let end = min(index + 5552, data.endIndex)
            for byte in data[index..<end] {
                a += UInt32(byte)
                b += a
            }
            a %= 65_521
            b %= 65_521
            index = end
        }
        let value = b << 16 | a
        return [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
}

enum PDFPredictor {
    static func decode(_ data: [UInt8], parameters: PDFDictionary) throws -> [UInt8] {
        let predictor = parameters["Predictor"]?.integer ?? 1
        guard predictor >= 10 else {
            guard predictor == 1 else { throw PDFError("unsupported TIFF predictor") }
            return data
        }
        let colours = parameters["Colors"]?.integer ?? 1
        let bits = parameters["BitsPerComponent"]?.integer ?? 8
        let columns = parameters["Columns"]?.integer ?? 1
        let pixelBytes = max(1, (colours * bits + 7) / 8)
        let rowLength = (colours * bits * columns + 7) / 8
        guard rowLength > 0 else { throw PDFError("bad predictor parameters") }
        var output: [UInt8] = []
        output.reserveCapacity(data.count)
        var previous = [UInt8](repeating: 0, count: rowLength)
        var index = 0
        while index + 1 + rowLength <= data.count {
            let filter = data[index]
            var row = Array(data[index + 1..<index + 1 + rowLength])
            for i in 0..<rowLength {
                let left = i >= pixelBytes ? Int(row[i - pixelBytes]) : 0
                let up = Int(previous[i])
                let upLeft = i >= pixelBytes ? Int(previous[i - pixelBytes]) : 0
                let predicted: Int
                switch filter {
                case 0: predicted = 0
                case 1: predicted = left
                case 2: predicted = up
                case 3: predicted = (left + up) / 2
                case 4:
                    let p = left + up - upLeft
                    let pa = abs(p - left), pb = abs(p - up), pc = abs(p - upLeft)
                    predicted = pa <= pb && pa <= pc ? left : pb <= pc ? up : upLeft
                default: throw PDFError("bad PNG predictor row filter")
                }
                row[i] = UInt8(truncatingIfNeeded: Int(row[i]) + predicted)
            }
            output.append(contentsOf: row)
            previous = row
            index += 1 + rowLength
        }
        return output
    }

    /// PNG "Up" filtering, matching `/Predictor 12`.
    static func encodeUp(_ data: Data, rowLength: Int) -> Data {
        guard rowLength > 0, !data.isEmpty else { return data }
        let rows = (data.count + rowLength - 1) / rowLength
        var output = Data(count: rows * (rowLength + 1))
        data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
                let input = source.bindMemory(to: UInt8.self)
                let out = destination.bindMemory(to: UInt8.self)
                for row in 0..<rows {
                    let start = row * rowLength
                    let target = row * (rowLength + 1)
                    out[target] = 2
                    let end = min(start + rowLength, input.count)
                    if row == 0 {
                        for i in start..<end { out[target + 1 + i - start] = input[i] }
                    } else {
                        for i in start..<end { out[target + 1 + i - start] = input[i] &- input[i - rowLength] }
                    }
                }
            }
        }
        return output
    }
}
