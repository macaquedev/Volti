import Foundation
import zlib

/// ZIP entries are raw DEFLATE. PDF and gzip streams have different wrappers
/// whose headers and checksums must be processed by zlib, not stripped first.
enum Deflate {
    enum Format {
        case raw, zlib, gzip

        var windowBits: Int32 {
            switch self {
            case .raw: -MAX_WBITS
            case .zlib: MAX_WBITS
            case .gzip: MAX_WBITS + 16
            }
        }
    }

    /// Return Data to the archive readers and [UInt8] to the PDF parser without
    /// another copy. The output bound is independent of untrusted size fields.
    static func decode<Output: RangeReplaceableCollection>(
        _ bytes: some ContiguousBytes, format: Format, limit: Int,
        allowingTrailing padding: (UInt8) -> Bool = { _ in false }
    ) throws -> Output where Output.Element == UInt8 {
        var stream = z_stream()
        guard inflateInit2_(&stream, format.windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw CocoaError(.fileReadCorruptFile) }
        defer { inflateEnd(&stream) }
        return try process(bytes, stream: &stream, limit: limit, padding: padding) { inflate(&$0, Z_NO_FLUSH) }
    }

    static func encode(_ data: Data, format: Format) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, format.windowBits, 8,
                            Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw CocoaError(.fileWriteUnknown) }
        defer { deflateEnd(&stream) }
        return try process(data, stream: &stream, limit: Int.max, padding: { _ in false }) { deflate(&$0, Z_FINISH) }
    }

    /// ZIP records the CRC outside the compressed stream, including stored entries.
    static func checksum(_ data: Data) throws -> Int {
        guard let count = uInt(exactly: data.count) else { throw CocoaError(.fileReadTooLarge) }
        return data.withUnsafeBytes { Int(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, count)) }
    }

    private static func process<Output: RangeReplaceableCollection>(
        _ bytes: some ContiguousBytes, stream: inout z_stream, limit: Int,
        padding: (UInt8) -> Bool, step: (inout z_stream) -> Int32
    ) throws -> Output where Output.Element == UInt8 {
        try bytes.withUnsafeBytes { input in
            guard limit >= 0, let count = uInt(exactly: input.count) else { throw CocoaError(.fileReadTooLarge) }
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = count
            var output = Output()
            // One extra byte distinguishes reaching the limit exactly (zlib
            // may still need to read the trailer) from exceeding it.
            var chunk = [UInt8](repeating: 0, count: min(65_535, limit) + 1)
            while true {
                let capacity = min(chunk.count - 1, limit - output.count) + 1
                let status = chunk.withUnsafeMutableBufferPointer { buffer in
                    stream.next_out = buffer.baseAddress
                    stream.avail_out = uInt(capacity)
                    return step(&stream)
                }
                guard status == Z_OK || status == Z_STREAM_END else { throw CocoaError(.fileReadCorruptFile) }
                let written = capacity - Int(stream.avail_out)
                guard written <= limit - output.count else { throw CocoaError(.fileReadTooLarge) }
                output.append(contentsOf: chunk.prefix(written))
                if status == Z_STREAM_END {
                    guard input.suffix(Int(stream.avail_in)).allSatisfy(padding) else { throw CocoaError(.fileReadCorruptFile) }
                    return output
                }
            }
        }
    }
}
