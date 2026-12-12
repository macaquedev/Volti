import CryptoKit
import Foundation

enum DropboxContentHash {
    private static let blockSize = 4 * 1024 * 1024

    /// The hash of the whole file, or of its first `length` bytes.
    static func of(_ url: URL, length: Int64? = nil) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var blockDigests = Data()
        var remaining = length ?? .max
        while remaining > 0, let block = try handle.read(upToCount: Int(min(Int64(blockSize), remaining))), !block.isEmpty {
            blockDigests.append(contentsOf: SHA256.hash(data: block))
            remaining -= Int64(block.count)
        }
        return SHA256.hash(data: blockDigests).map { String(format: "%02x", $0) }.joined()
    }
}
