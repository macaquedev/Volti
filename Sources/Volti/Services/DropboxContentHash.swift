import CryptoKit
import Foundation

enum DropboxContentHash {
    private static let blockSize = 4 * 1024 * 1024

    static func of(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var blockDigests = Data()
        while let block = try handle.read(upToCount: blockSize), !block.isEmpty {
            blockDigests.append(contentsOf: SHA256.hash(data: block))
        }
        return SHA256.hash(data: blockDigests).map { String(format: "%02x", $0) }.joined()
    }
}
