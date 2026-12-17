import Foundation

/// Nested gzip members occur in forScore’s .4se entries.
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
        guard data.count >= 18, isGzip(data) else { throw PlistError(message: "not a gzip stream") }
        // Check ISIZE first, then enforce it during expansion. zlib also checks
        // the CRC and length, even for an empty or nested member.
        let expected = data.suffix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard expected <= min(limit, maxOutput) else { throw PlistError(message: "gzip output too large") }
        do { return try Deflate.decode(data, format: .gzip, limit: expected) }
        catch { throw PlistError(message: "Invalid or damaged gzip stream.") }
    }
}
