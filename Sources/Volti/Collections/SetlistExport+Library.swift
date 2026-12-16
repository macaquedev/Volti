import CryptoKit
import Foundation

extension SetlistExport {
    /// forScore identifiers belong to individual setlist items, including repeats.
    init(setlist: Setlist, items: [SetlistItem], scoresByID: [Int64: Score], identifiers: [Int64: UUID] = [:]) throws {
        guard let listID = setlist.id, !setlist.isFolder else {
            throw PlistError(message: "Choose a saved setlist to share.")
        }
        let ordered = items.filter { $0.setlistID == listID }.sorted { $0.position < $1.position }
        let rows = try ordered.map { item -> Entry in
            guard let itemID = item.id else { throw PlistError(message: "Save setlist changes before sharing.") }
            let key = "\(setlist.createdAt.timeIntervalSince1970):\(listID):\(itemID)"
            let identifier = identifiers[itemID] ?? Self.identifier("item:\(key)")
            if let scoreID = item.scoreID, let score = scoresByID[scoreID] {
                return Entry(scoreID: scoreID, title: score.title, filename: score.filename, identifier: identifier)
            }
            if item.scoreID == nil, let title = item.placeholderTitle {
                let path = Self.identifier("placeholder:\(key)").uuidString
                return Entry(scoreID: nil, title: title, filename: path, identifier: identifier)
            }
            throw PlistError(message: "The setlist contains an unavailable score.")
        }
        self.init(title: setlist.title, entries: rows)
    }

    /// A deterministic UUIDv8 when there is no original forScore identifier.
    private static func identifier(_ key: String) -> UUID {
        let hash = SHA256.hash(data: Data("Volti:\(key)".utf8))
        var bytes = hash.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) }
        bytes.6 = (bytes.6 & 0x0F) | 0x80
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }
}
