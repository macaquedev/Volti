import Foundation
#if canImport(Compression)
import Compression
#endif

/// Unwraps gzip members (possibly nested, as in forScore's `.4se` entries) by parsing the header
/// and trailer here and handing only the raw deflate stream to the decoder.
enum Gzip {
    static let maxOutput = 512 * 1024 * 1024

    static func isGzip(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    static func decompressFully(_ data: Data) throws -> Data {
        var current = data
        var layers = 0
        while isGzip(current) {
            guard layers < 4 else { throw PlistError(message: "gzip nested too deeply") }
            current = try decompress(current)
            layers += 1
        }
        return current
    }

    static func decompress(_ data: Data, limit: Int = maxOutput) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else {
            throw PlistError(message: "not a gzip stream")
        }
        let flags = bytes[3]
        var position = 10
        if flags & 0x04 != 0 {
            guard position + 2 <= bytes.count else { throw PlistError(message: "truncated gzip header") }
            position += 2 + Int(bytes[position]) + Int(bytes[position + 1]) << 8
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            guard let end = bytes[min(position, bytes.count)...].firstIndex(of: 0) else { throw PlistError(message: "truncated gzip header") }
            position = end + 1
        }
        if flags & 0x02 != 0 { position += 2 }
        let trailer = bytes.count - 8
        guard position < trailer else { throw PlistError(message: "truncated gzip stream") }
        let expected = Int(bytes[trailer + 4]) | Int(bytes[trailer + 5]) << 8 | Int(bytes[trailer + 6]) << 16 | Int(bytes[trailer + 7]) << 24
        guard expected <= min(limit, maxOutput) else { throw PlistError(message: "gzip output too large") }
        let output = try inflate(bytes, from: position, to: trailer, expectedSize: expected)
        guard output.count == expected else { throw PlistError(message: "gzip size mismatch") }
        return Data(output)
    }

    private static func inflate(_ bytes: [UInt8], from start: Int, to end: Int, expectedSize: Int) throws -> [UInt8] {
        #if canImport(Compression)
        if expectedSize == 0 { return [] }
        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = bytes.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(
                    destination.baseAddress!, expectedSize, source.baseAddress! + start, end - start, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { throw PlistError(message: "deflate decoding failed") }
        return output
        #else
        return try Inflate.run(bytes, from: start, to: end, expectedSize: expectedSize)
        #endif
    }
}
