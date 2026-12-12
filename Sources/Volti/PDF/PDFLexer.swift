import Foundation

struct PDFError: Error, LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Parses PDF objects from a byte buffer. Never trusts the input: every read is bounds-checked.
struct PDFLexer {
    let bytes: [UInt8]
    var position: Int
    private var depth = 0
    private static let maximumDepth = 64

    init(bytes: [UInt8], position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0 || byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "["),
             UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"), UInt8(ascii: "%"):
            true
        default: false
        }
    }

    private static func isRegular(_ byte: UInt8) -> Bool { !isWhitespace(byte) && !isDelimiter(byte) }

    var atEnd: Bool { position >= bytes.count }

    func peek(_ offset: Int = 0) -> UInt8? {
        let index = position + offset
        return index < bytes.count && index >= 0 ? bytes[index] : nil
    }

    mutating func skipWhitespace() {
        while let byte = peek() {
            if Self.isWhitespace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while let next = peek(), next != 10, next != 13 { position += 1 }
            } else {
                return
            }
        }
    }

    /// The next run of regular characters, without consuming it.
    func peekKeyword() -> String {
        var end = position
        while end < bytes.count, Self.isRegular(bytes[end]) { end += 1 }
        return String(decoding: bytes[position..<end], as: UTF8.self)
    }

    mutating func keyword() -> String {
        let word = peekKeyword()
        position += word.utf8.count
        return word
    }

    mutating func expect(_ word: String) throws {
        skipWhitespace()
        guard keyword() == word else { throw PDFError("expected \(word) at \(position)") }
    }

    mutating func parseValue() throws -> PDFValue {
        skipWhitespace()
        guard let byte = peek() else { throw PDFError("unexpected end of data") }
        switch byte {
        case UInt8(ascii: "/"):
            return .name(parseName())
        case UInt8(ascii: "("):
            return .string(try parseLiteralString())
        case UInt8(ascii: "<"):
            if peek(1) == UInt8(ascii: "<") { return .dictionary(try parseDictionary()) }
            return .string(try parseHexString())
        case UInt8(ascii: "["):
            return .array(try parseArray())
        case UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "0")...UInt8(ascii: "9"):
            return try parseNumberOrReference()
        default:
            let word = keyword()
            switch word {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            default: throw PDFError("unexpected token \"\(word.prefix(20))\" at \(position)")
            }
        }
    }

    private mutating func nested<T>(_ body: (inout PDFLexer) throws -> T) throws -> T {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maximumDepth else { throw PDFError("objects nested too deeply") }
        return try body(&self)
    }

    mutating func parseDictionary() throws -> PDFDictionary {
        try nested { lexer in
            lexer.position += 2
            var dictionary = PDFDictionary()
            while true {
                lexer.skipWhitespace()
                guard let byte = lexer.peek() else { throw PDFError("unterminated dictionary") }
                if byte == UInt8(ascii: ">") {
                    guard lexer.peek(1) == UInt8(ascii: ">") else { throw PDFError("bad dictionary end") }
                    lexer.position += 2
                    return dictionary
                }
                guard byte == UInt8(ascii: "/") else { throw PDFError("dictionary key is not a name at \(lexer.position)") }
                let key = lexer.parseName()
                dictionary[key] = try lexer.parseValue()
            }
        }
    }

    private mutating func parseArray() throws -> [PDFValue] {
        try nested { lexer in
            lexer.position += 1
            var items: [PDFValue] = []
            while true {
                lexer.skipWhitespace()
                guard let byte = lexer.peek() else { throw PDFError("unterminated array") }
                if byte == UInt8(ascii: "]") {
                    lexer.position += 1
                    return items
                }
                items.append(try lexer.parseValue())
            }
        }
    }

    private mutating func parseName() -> String {
        position += 1
        var scalars = String.UnicodeScalarView()
        while let byte = peek(), Self.isRegular(byte) {
            if byte == UInt8(ascii: "#"), let high = peek(1).flatMap(Self.hexValue), let low = peek(2).flatMap(Self.hexValue) {
                scalars.append(Unicode.Scalar(high << 4 | low))
                position += 3
            } else {
                scalars.append(Unicode.Scalar(byte))
                position += 1
            }
        }
        return String(scalars)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    private mutating func parseHexString() throws -> Data {
        position += 1
        var output = Data()
        var high: UInt8?
        while let byte = peek() {
            position += 1
            if byte == UInt8(ascii: ">") {
                if let high { output.append(high << 4) }
                return output
            }
            guard let value = Self.hexValue(byte) else {
                if Self.isWhitespace(byte) { continue }
                throw PDFError("bad hex string")
            }
            if let pending = high {
                output.append(pending << 4 | value)
                high = nil
            } else {
                high = value
            }
        }
        throw PDFError("unterminated hex string")
    }

    private mutating func parseLiteralString() throws -> Data {
        position += 1
        var output = Data()
        var nesting = 1
        while let byte = peek() {
            position += 1
            switch byte {
            case UInt8(ascii: "("):
                nesting += 1
                output.append(byte)
            case UInt8(ascii: ")"):
                nesting -= 1
                if nesting == 0 { return output }
                output.append(byte)
            case UInt8(ascii: "\\"):
                guard let escaped = peek() else { throw PDFError("unterminated string") }
                position += 1
                switch escaped {
                case UInt8(ascii: "n"): output.append(10)
                case UInt8(ascii: "r"): output.append(13)
                case UInt8(ascii: "t"): output.append(9)
                case UInt8(ascii: "b"): output.append(8)
                case UInt8(ascii: "f"): output.append(12)
                case 13:
                    if peek() == 10 { position += 1 }
                case 10: break
                case UInt8(ascii: "0")...UInt8(ascii: "7"):
                    var value = Int(escaped - UInt8(ascii: "0"))
                    for _ in 0..<2 {
                        guard let digit = peek(), digit >= UInt8(ascii: "0"), digit <= UInt8(ascii: "7") else { break }
                        value = value * 8 + Int(digit - UInt8(ascii: "0"))
                        position += 1
                    }
                    output.append(UInt8(truncatingIfNeeded: value))
                default: output.append(escaped)
                }
            default:
                output.append(byte)
            }
        }
        throw PDFError("unterminated string")
    }

    private mutating func parseNumber() throws -> PDFValue {
        let start = position
        while let byte = peek(), byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".")
            || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")) {
            position += 1
        }
        let text = String(decoding: bytes[start..<position], as: UTF8.self)
        if !text.contains("."), let integer = Int(text) { return .integer(integer) }
        if let real = Double(text) { return .real(real) }
        if text.hasPrefix("--"), let real = Double(text.dropFirst()) { return .real(real) }
        throw PDFError("bad number \"\(text)\"")
    }

    private mutating func parseNumberOrReference() throws -> PDFValue {
        let first = try parseNumber()
        guard case .integer(let number) = first, number >= 0 else { return first }
        let saved = position
        skipWhitespace()
        if let byte = peek(), byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9"),
           case .integer(let generation) = try parseNumber(), generation >= 0 {
            skipWhitespace()
            if peek() == UInt8(ascii: "R"), peek(1).map({ !Self.isRegular($0) }) ?? true {
                position += 1
                return .reference(PDFReference(number: number, generation: generation))
            }
        }
        position = saved
        return first
    }

    /// Reads `n g obj`, returning the object number and generation.
    mutating func parseObjectHeader() throws -> PDFReference {
        skipWhitespace()
        guard case .integer(let number) = try parseNumber() else { throw PDFError("bad object number") }
        skipWhitespace()
        guard case .integer(let generation) = try parseNumber() else { throw PDFError("bad generation") }
        try expect("obj")
        return PDFReference(number: number, generation: generation)
    }

    /// After a stream dictionary: the offset of the first data byte, or `nil` if no stream follows.
    mutating func streamDataStart() -> Int? {
        skipWhitespace()
        guard peekKeyword() == "stream" else { return nil }
        position += 6
        if peek() == 13 { position += 1 }
        if peek() == 10 { position += 1 }
        return position
    }

    func find(_ needle: [UInt8], from start: Int, limit: Int? = nil) -> Int? {
        let end = min(bytes.count - needle.count, limit ?? bytes.count)
        guard start <= end, let first = needle.first else { return nil }
        var index = start
        while index <= end {
            if bytes[index] == first, bytes[index..<index + needle.count].elementsEqual(needle) { return index }
            index += 1
        }
        return nil
    }
}
