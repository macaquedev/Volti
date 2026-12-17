import Foundation

extension Gzip {
    static func compress(_ data: Data) throws -> Data {
        do { return try Deflate.encode(data, format: .gzip) }
        catch { throw PlistError(message: "Unable to compress the archive.") }
    }
}
