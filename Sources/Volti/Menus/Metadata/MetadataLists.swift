import Foundation

enum MetadataLists {
    static func adding(_ values: [String], to existing: [String]) -> String? {
        var seen = Set<String>()
        let combined = (existing + values).filter { seen.insert($0.lowercased()).inserted }
        return combined.isEmpty ? nil : combined.joined(separator: ", ")
    }
}
