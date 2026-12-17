import Foundation

enum MetadataLists {
    /// Add never removes existing entries. If nothing is new, preserve the
    /// stored spelling and separators so a batch save leaves that row alone.
    static func adding(_ values: [String], to existing: [String], preserving original: String? = nil) -> String? {
        var seen = Set(existing.map { $0.lowercased() })
        let additions = values.filter { seen.insert($0.lowercased()).inserted }
        if additions.isEmpty, let original { return original }
        let combined = existing + additions
        return combined.isEmpty ? nil : combined.joined(separator: ", ")
    }
}
