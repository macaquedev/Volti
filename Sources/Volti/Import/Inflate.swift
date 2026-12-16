import Foundation

/// Portable raw-deflate decoder (RFC 1951) after zlib's `puff`. Used where the Compression
/// framework is unavailable, such as the Linux command-line checks of the importer.
enum Inflate {
    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(lengths: [Int]) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for length in lengths { counts[length] += 1 }
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<15 { offsets[length + 1] = offsets[length] + counts[length] }
            for (symbol, length) in lengths.enumerated() where length != 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var position: Int
        let end: Int
        var buffer = 0
        var bufferedBits = 0

        mutating func bits(_ count: Int) throws -> Int {
            while bufferedBits < count {
                guard position < end else { throw PlistError(message: "deflate input truncated") }
                buffer |= Int(bytes[position]) << bufferedBits
                position += 1
                bufferedBits += 8
            }
            let value = buffer & ((1 << count) - 1)
            buffer >>= count
            bufferedBits -= count
            return value
        }

        mutating func decode(_ table: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for length in 1...15 {
                code |= try bits(1)
                let count = table.counts[length]
                if code - count < first { return table.symbols[index + (code - first)] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw PlistError(message: "bad deflate code")
        }
    }

    static func run(_ bytes: [UInt8], from start: Int, to end: Int, expectedSize: Int) throws -> [UInt8] {
        var reader = Reader(bytes: bytes, position: start, end: end)
        var output: [UInt8] = []
        output.reserveCapacity(min(expectedSize, 1 << 22))
        var isFinal = false
        while !isFinal {
            isFinal = try reader.bits(1) == 1
            switch try reader.bits(2) {
            case 0: try stored(&reader, &output)
            case 1: try block(&reader, &output, fixedLiterals, fixedDistances, expectedSize)
            case 2:
                let (literals, distances) = try dynamicTables(&reader)
                try block(&reader, &output, literals, distances, expectedSize)
            default: throw PlistError(message: "bad deflate block")
            }
            guard output.count <= expectedSize else { throw PlistError(message: "deflate output exceeds declared size") }
        }
        return output
    }

    private static func stored(_ reader: inout Reader, _ output: inout [UInt8]) throws {
        reader.buffer = 0
        reader.bufferedBits = 0
        guard reader.position + 4 <= reader.end else { throw PlistError(message: "deflate input truncated") }
        let length = Int(reader.bytes[reader.position]) | Int(reader.bytes[reader.position + 1]) << 8
        reader.position += 4
        guard reader.position + length <= reader.end else { throw PlistError(message: "deflate input truncated") }
        output.append(contentsOf: reader.bytes[reader.position..<reader.position + length])
        reader.position += length
    }

    private static let fixedLiterals = Huffman(lengths: (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
    private static let fixedDistances = Huffman(lengths: [Int](repeating: 5, count: 30))

    private static func dynamicTables(_ reader: inout Reader) throws -> (Huffman, Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeLengthCount = try reader.bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw PlistError(message: "bad deflate table") }
        var codeLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeLengthCount { codeLengths[codeLengthOrder[index]] = try reader.bits(3) }
        let codeTable = Huffman(lengths: codeLengths)
        var lengths: [Int] = []
        while lengths.count < literalCount + distanceCount {
            let symbol = try reader.decode(codeTable)
            if symbol < 16 {
                lengths.append(symbol)
                continue
            }
            let repeated: Int
            let count: Int
            switch symbol {
            case 16:
                guard let previous = lengths.last else { throw PlistError(message: "bad deflate repeat") }
                repeated = previous
                count = 3 + (try reader.bits(2))
            case 17:
                repeated = 0
                count = 3 + (try reader.bits(3))
            default:
                repeated = 0
                count = 11 + (try reader.bits(7))
            }
            lengths.append(contentsOf: [Int](repeating: repeated, count: count))
        }
        guard lengths.count == literalCount + distanceCount else { throw PlistError(message: "bad deflate table") }
        return (Huffman(lengths: Array(lengths[..<literalCount])), Huffman(lengths: Array(lengths[literalCount...])))
    }

    private static func block(_ reader: inout Reader, _ output: inout [UInt8], _ literals: Huffman, _ distances: Huffman, _ limit: Int) throws {
        while true {
            let symbol = try reader.decode(literals)
            if symbol < 256 {
                guard output.count < limit else { throw PlistError(message: "deflate literal exceeds size") }
                output.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < lengthBase.count else { throw PlistError(message: "bad deflate length") }
                let length = lengthBase[lengthIndex] + (try reader.bits(lengthExtra[lengthIndex]))
                let distanceIndex = try reader.decode(distances)
                guard distanceIndex < distanceBase.count else { throw PlistError(message: "bad deflate distance") }
                let distance = distanceBase[distanceIndex] + (try reader.bits(distanceExtra[distanceIndex]))
                guard distance <= output.count else { throw PlistError(message: "deflate distance too far") }
                guard length <= limit - output.count else { throw PlistError(message: "deflate run exceeds size") }
                for _ in 0..<length { output.append(output[output.count - distance]) }
            }
        }
    }
}
