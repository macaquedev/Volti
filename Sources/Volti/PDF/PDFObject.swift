import Foundation

struct PDFReference: Hashable, Sendable {
    var number: Int
    var generation: Int
}

indirect enum PDFValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int)
    case real(Double)
    /// The name's bytes as Latin-1, with `#xx` escapes decoded.
    case name(String)
    case string(Data)
    case array([PDFValue])
    case dictionary(PDFDictionary)
    case reference(PDFReference)

    static func text(_ string: String) -> PDFValue { .string(PDFText.encode(string)) }

    static func number(_ value: Double) -> PDFValue {
        value == value.rounded() && abs(value) < 1e9 ? .integer(Int(value)) : .real(value)
    }

    static func rect(_ rect: CGRect) -> PDFValue {
        .array([.number(rect.minX), .number(rect.minY), .number(rect.maxX), .number(rect.maxY)].map(PDFValue.rounded))
    }

    static func rounded(_ value: PDFValue) -> PDFValue {
        guard case .real(let number) = value else { return value }
        return .real((number * 1000).rounded() / 1000)
    }

    var dictionary: PDFDictionary? {
        if case .dictionary(let value) = self { return value }
        return nil
    }

    var array: [PDFValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var reference: PDFReference? {
        if case .reference(let value) = self { return value }
        return nil
    }

    var name: String? {
        if case .name(let value) = self { return value }
        return nil
    }

    var integer: Int? {
        switch self {
        case .integer(let value): value
        case .real(let value): Int(exactly: value.rounded(.towardZero))
        default: nil
        }
    }

    var double: Double? {
        switch self {
        case .integer(let value): Double(value)
        case .real(let value): value
        default: nil
        }
    }

    var stringData: Data? {
        if case .string(let value) = self { return value }
        return nil
    }

    var text: String? { stringData.map(PDFText.decode) }
}

/// A dictionary that keeps its keys in file order, so rewritten objects stay recognisable.
struct PDFDictionary: Equatable, Sendable {
    private(set) var keys: [String] = []
    private var values: [String: PDFValue] = [:]

    init() {}

    init(_ pairs: KeyValuePairs<String, PDFValue>) {
        for (key, value) in pairs { self[key] = value }
    }

    subscript(key: String) -> PDFValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    var entries: [(key: String, value: PDFValue)] { keys.map { ($0, values[$0] ?? .null) } }
}

enum PDFText {
    /// PDFDocEncoding covers ASCII; anything else is written as UTF-16BE with a byte-order mark.
    static func encode(_ string: String) -> Data {
        if string.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) {
            return Data(string.utf8)
        }
        var data = Data([0xFE, 0xFF])
        for unit in string.utf16 { data.append(contentsOf: [UInt8(unit >> 8), UInt8(unit & 0xFF)]) }
        return data
    }

    static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data)
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            var units: [UInt16] = []
            var index = 2
            while index + 1 < bytes.count {
                units.append(UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]))
                index += 2
            }
            return String(decoding: units, as: UTF16.self)
        }
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(decoding: bytes.dropFirst(3), as: UTF8.self)
        }
        return String(bytes.map { Character(Unicode.Scalar($0)) })
    }
}

enum PDFSerializer {
    static func data(_ value: PDFValue) -> Data {
        var output = Data()
        write(value, to: &output)
        return output
    }

    static func write(_ value: PDFValue, to output: inout Data) {
        switch value {
        case .null: output.append(contentsOf: Array("null".utf8))
        case .bool(let flag): output.append(contentsOf: Array((flag ? "true" : "false").utf8))
        case .integer(let number): output.append(contentsOf: Array(String(number).utf8))
        case .real(let number): output.append(contentsOf: Array(format(number).utf8))
        case .name(let name): writeName(name, to: &output)
        case .string(let bytes): writeString(bytes, to: &output)
        case .array(let items):
            output.append(UInt8(ascii: "["))
            for (index, item) in items.enumerated() {
                if index > 0 { output.append(UInt8(ascii: " ")) }
                write(item, to: &output)
            }
            output.append(UInt8(ascii: "]"))
        case .dictionary(let dictionary):
            output.append(contentsOf: Array("<<".utf8))
            for (key, item) in dictionary.entries {
                writeName(key, to: &output)
                output.append(UInt8(ascii: " "))
                write(item, to: &output)
                output.append(UInt8(ascii: " "))
            }
            output.append(contentsOf: Array(">>".utf8))
        case .reference(let reference):
            output.append(contentsOf: Array("\(reference.number) \(reference.generation) R".utf8))
        }
    }

    static func format(_ number: Double) -> String { format(number, precision: 4) }

    private static func format(_ number: Double, precision: Int) -> String {
        guard number.isFinite else { return "0" }
        if number == number.rounded(), abs(number) < 1e15 { return String(Int(number)) }
        var text = String(format: "%.*f", precision, number)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    // A small coefficient error is multiplied by the page-space coordinate.
    // Offset MediaBoxes can otherwise move the page away from its annotations.
    static func matrix(_ values: [Double]) -> String {
        values.map { format($0, precision: 8) }.joined(separator: " ")
    }

    private static func writeName(_ name: String, to output: inout Data) {
        output.append(UInt8(ascii: "/"))
        for scalar in name.unicodeScalars {
            let byte = UInt8(truncatingIfNeeded: scalar.value)
            if byte > 0x20, byte < 0x7F, byte != UInt8(ascii: "#"), !PDFLexer.isDelimiter(byte) {
                output.append(byte)
            } else {
                output.append(contentsOf: Array(String(format: "#%02X", byte).utf8))
            }
        }
    }

    private static func writeString(_ bytes: Data, to output: inout Data) {
        if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            output.append(UInt8(ascii: "("))
            for byte in bytes {
                if byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")") || byte == UInt8(ascii: "\\") {
                    output.append(UInt8(ascii: "\\"))
                }
                output.append(byte)
            }
            output.append(UInt8(ascii: ")"))
        } else {
            output.append(UInt8(ascii: "<"))
            for byte in bytes { output.append(contentsOf: Array(String(format: "%02X", byte).utf8)) }
            output.append(UInt8(ascii: ">"))
        }
    }
}
