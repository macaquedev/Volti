import Foundation

enum PlistValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int64)
    case real(Double)
    case date(Date)
    case data(Data)
    case string(String)
    case array([PlistValue])
    case dict([String: PlistValue])
    case uid(Int)

    var string: String? { if case .string(let value) = self { return value } else { return nil } }
    var array: [PlistValue]? { if case .array(let value) = self { return value } else { return nil } }
    var dict: [String: PlistValue]? { if case .dict(let value) = self { return value } else { return nil } }
    var data: Data? { if case .data(let value) = self { return value } else { return nil } }
    var date: Date? { if case .date(let value) = self { return value } else { return nil } }

    var int: Int? {
        switch self {
        case .int(let value): Int(exactly: value)
        case .real(let value): Int(exactly: value.rounded())
        case .bool(let value): value ? 1 : 0
        default: nil
        }
    }

    var double: Double? {
        switch self {
        case .real(let value): value
        case .int(let value): Double(value)
        default: nil
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let value): value
        case .int(let value): value != 0
        default: nil
        }
    }
}

struct PlistError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Reads `bplist00` data directly: `PropertyListSerialization` hides the UID values that
/// NSKeyedArchiver graphs depend on.
struct BinaryPlist {
    private static let magic = Array("bplist00".utf8)
    private static let maxDepth = 64
    private static let appleEpoch: TimeInterval = 978_307_200

    private let bytes: [UInt8]
    private let offsetSize: Int
    private let refSize: Int
    private let offsets: [Int]
    private var cache: [Int: PlistValue] = [:]

    // Bound both offset-table entries and decoded payloads. Multiple offsets may
    // point into the same bytes, so the input length alone is insufficient.
    private let maxStringBytes: Int
    private var remainingBytes: Int
    private var remainingReferences: Int

    static func parse(_ data: Data, maxObjects: Int = .max, maxStringBytes: Int = .max) throws -> PlistValue {
        var plist = try BinaryPlist(bytes: [UInt8](data), maxObjects: maxObjects, maxStringBytes: maxStringBytes)
        return try plist.object(at: plist.top, depth: 0)
    }

    private let top: Int

    private init(bytes: [UInt8], maxObjects: Int, maxStringBytes: Int) throws {
        self.maxStringBytes = maxStringBytes
        remainingBytes = bytes.count
        remainingReferences = min(bytes.count, maxObjects)
        guard bytes.count > Self.magic.count + 32, Array(bytes.prefix(Self.magic.count)) == Self.magic else {
            throw PlistError(message: "not a binary property list")
        }
        self.bytes = bytes
        let trailer = bytes.count - 32
        offsetSize = Int(bytes[trailer + 6])
        refSize = Int(bytes[trailer + 7])
        guard (1...8).contains(offsetSize), (1...8).contains(refSize) else { throw PlistError(message: "bad plist trailer") }
        let count = try Self.integer(bytes, at: trailer + 8, size: 8)
        top = try Self.integer(bytes, at: trailer + 16, size: 8)
        let tableStart = try Self.integer(bytes, at: trailer + 24, size: 8)
        guard count > 0, count <= maxObjects, count <= bytes.count, tableStart >= 0, tableStart + count * offsetSize <= trailer else {
            throw PlistError(message: "bad plist offset table")
        }
        let width = offsetSize
        offsets = try (0..<count).map { try Self.integer(bytes, at: tableStart + $0 * width, size: width) }
        guard top < count else { throw PlistError(message: "bad plist top object") }
    }

    private static func integer(_ bytes: [UInt8], at offset: Int, size: Int) throws -> Int {
        guard offset >= 0, size <= 8, offset + size <= bytes.count else { throw PlistError(message: "plist read out of range") }
        var value: UInt64 = 0
        for byte in bytes[offset..<offset + size] { value = value << 8 | UInt64(byte) }
        guard value <= UInt64(Int32.max) * 4 else { throw PlistError(message: "plist integer too large") }
        return Int(value)
    }

    private func length(_ nibble: Int, at position: inout Int) throws -> Int {
        guard nibble == 0xF else { return nibble }
        guard position < bytes.count, bytes[position] >> 4 == 0x1 else { throw PlistError(message: "bad plist length") }
        let size = 1 << Int(bytes[position] & 0xF)
        let value = try Self.integer(bytes, at: position + 1, size: size)
        position += 1 + size
        return value
    }

    private mutating func slice(_ position: Int, _ count: Int) throws -> ArraySlice<UInt8> {
        guard position >= 0, count >= 0, count <= remainingBytes, position + count <= bytes.count else {
            throw PlistError(message: "plist read out of range")
        }
        remainingBytes -= count
        return bytes[position..<position + count]
    }

    private mutating func object(at index: Int, depth: Int) throws -> PlistValue {
        if let cached = cache[index] { return cached }
        guard depth < Self.maxDepth, index >= 0, index < offsets.count else { throw PlistError(message: "bad plist reference") }
        var position = offsets[index]
        guard position < bytes.count else { throw PlistError(message: "bad plist offset") }
        let marker = bytes[position]
        position += 1
        let nibble = Int(marker & 0xF)
        let value: PlistValue
        switch marker >> 4 {
        case 0x0:
            switch marker {
            case 0x08: value = .bool(false)
            case 0x09: value = .bool(true)
            default: throw PlistError(message: "unsupported plist marker")
            }
        case 0x1:
            let size = 1 << nibble
            guard size <= 8 else { throw PlistError(message: "plist integer too wide") }
            var raw: UInt64 = 0
            for byte in try slice(position, size) { raw = raw << 8 | UInt64(byte) }
            value = .int(size == 8 ? Int64(bitPattern: raw) : Int64(raw))
        case 0x2:
            let size = 1 << nibble
            var raw: UInt64 = 0
            for byte in try slice(position, size) { raw = raw << 8 | UInt64(byte) }
            switch size {
            case 4: value = .real(Double(Float(bitPattern: UInt32(raw))))
            case 8: value = .real(Double(bitPattern: raw))
            default: throw PlistError(message: "unsupported plist real")
            }
        case 0x3:
            var raw: UInt64 = 0
            for byte in try slice(position, 8) { raw = raw << 8 | UInt64(byte) }
            value = .date(Date(timeIntervalSince1970: Double(bitPattern: raw) + Self.appleEpoch))
        case 0x4:
            let count = try length(nibble, at: &position)
            value = .data(Data(try slice(position, count)))
        case 0x5, 0x6:
            // The share format limits UTF-8 bytes. A single accent can cause the
            // plist writer to store an otherwise ASCII field entirely in UTF-16.
            let count = try length(nibble, at: &position)
            guard count <= maxStringBytes else { throw PlistError(message: "plist string too long") }
            let text: String
            if marker >> 4 == 0x5 {
                text = String(decoding: try slice(position, count), as: UTF8.self)
            } else {
                let raw = try slice(position, count * 2)
                let units = stride(from: raw.startIndex, to: raw.endIndex, by: 2).map { UInt16(raw[$0]) << 8 | UInt16(raw[$0 + 1]) }
                text = String(decoding: units, as: UTF16.self)
            }
            guard text.utf8.count <= maxStringBytes else { throw PlistError(message: "plist string too long") }
            value = .string(text)
        case 0x8:
            value = .uid(try Self.integer(bytes, at: position, size: nibble + 1))
        case 0xA:
            let count = try length(nibble, at: &position)
            var items: [PlistValue] = []
            for ref in try references(at: position, count: count) { items.append(try object(at: ref, depth: depth + 1)) }
            value = .array(items)
        case 0xD:
            let count = try length(nibble, at: &position)
            let refs = try references(at: position, count: count * 2)
            var map: [String: PlistValue] = [:]
            for pair in 0..<count {
                guard case .string(let key) = try object(at: refs[pair], depth: depth + 1) else {
                    throw PlistError(message: "non-string plist key")
                }
                guard map[key] == nil else { throw PlistError(message: "duplicate plist key") }
                map[key] = try object(at: refs[count + pair], depth: depth + 1)
            }
            value = .dict(map)
        default:
            throw PlistError(message: "unsupported plist marker")
        }
        cache[index] = value
        return value
    }

    private mutating func references(at position: Int, count: Int) throws -> [Int] {
        guard count <= remainingReferences else { throw PlistError(message: "bad plist count") }
        remainingReferences -= count
        return try (0..<count).map { try Self.integer(bytes, at: position + $0 * refSize, size: refSize) }
    }
}
