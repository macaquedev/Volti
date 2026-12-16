import Foundation
import zlib

extension Gzip {
    /// zlib writes the gzip header, CRC32 and uncompressed length in gzip mode.
    static func compress(_ data: Data) throws -> Data {
        guard let count = uInt(exactly: data.count) else {
            throw PlistError(message: "The archive is too large to compress.")
        }
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8,
                            Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw PlistError(message: "Unable to start gzip compression.")
        }
        defer { deflateEnd(&stream) }

        // Only allocate a chunk of scratch space, even for a setlist containing many PDFs.
        var chunk = Data(count: 64 * 1024)
        var result = Data()
        try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = count
            while true {
                let status = chunk.withUnsafeMutableBytes { output in
                    stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(output.count)
                    return deflate(&stream, Z_FINISH)
                }
                guard status == Z_OK || status == Z_STREAM_END else {
                    throw PlistError(message: "Failed to compress the archive.")
                }
                result.append(chunk.prefix(chunk.count - Int(stream.avail_out)))
                if status == Z_STREAM_END { break }
            }
        }
        return result
    }
}
