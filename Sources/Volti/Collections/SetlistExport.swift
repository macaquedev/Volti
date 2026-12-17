import Foundation

struct ArchivePreferences: Equatable, Sendable, Codable {
    var editable = false
    var extras = true
    var limitSharing = false
    var numbers = true
    var composers = true
    var alphabetical = false

    /// Restrictions belong to a single export, never to a subsequent share.
    var unrestricted: Self {
        var copy = self
        copy.limitSharing = false
        return copy
    }
}

/// A snapshot of a setlist for export. The caller supplies the chosen rendition of each PDF.
struct SetlistExport: Sendable {
    enum Format: Sendable { case editable, mostCompatible, includeScores }

    struct Entry: Sendable {
        let scoreID: Int64?
        let title: String
        let filename: String
        let identifier: UUID
    }

    let title: String
    let entries: [Entry]


    /// The plain text activity starts with a blank line and a heading. The
    /// composers option also controls quotation marks around each title.
    func text(_ options: ArchivePreferences, composer: (Int64) -> String?) -> String {
        let ordered = options.alphabetical
            ? entries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            : entries
        var result = "\n\(title)\n\n"
        for (index, entry) in ordered.enumerated() {
            if options.numbers { result += "\(index + 1). " }
            if options.composers {
                result += "“\(entry.title)”"
                if let name = entry.scoreID.flatMap(composer), !name.isEmpty { result += " by " + name }
            } else {
                result += entry.title
            }
            result += "\n"
        }
        return result
    }
    /// Render each PDF once. The archive still contains a file row for every occurrence.
    var scoreIDs: [Int64] {
        var seen = Set<Int64>()
        return entries.compactMap(\.scoreID).filter { seen.insert($0).inserted }
    }

    func data(for format: Format, filesByID: [Int64: ForScoreFile] = [:]) throws -> Data {
        if format == .editable { return try editable() }

        let rows = NSMutableArray(capacity: entries.count)
        for entry in entries {
            var fields: [String: Any] = ["Title": entry.title, "FilePath": entry.filename,
                                         "Identifier": entry.identifier.uuidString]
            if entry.scoreID == nil { fields["Placeholder"] = 1 }
            rows.add(ArchivedRow(fields))
        }
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.encode(rows, forKey: "setlist")
        if format == .includeScores {
            let files: [[String: Any]] = try entries.map { entry in
                guard let id = entry.scoreID else {
                    return ["\(entry.filename)|title": entry.title, "pdfData": Data()]
                }
                guard let file = filesByID[id] else {
                    throw PlistError(message: "No PDF data was supplied for “\(entry.title)”.")
                }
                return try file.fields(filename: entry.filename, title: entry.title)
            }
            archiver.encode(files as NSArray, forKey: "files")
        }
        archiver.finishEncoding()
        return try Gzip.compress(archiver.encodedData)
    }

    private func editable() throws -> Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n"
        xml += "<forScore kind=\"setlist\" version=\"1.0\" title=\"\(try Self.attribute(title))\">\n"
        for entry in entries {
            let title = try Self.attribute(entry.title)
            if entry.scoreID == nil {
                xml += "\t<placeholder title=\"\(title)\" />\n"
            } else {
                xml += "\t<score title=\"\(title)\" path=\"\(try Self.attribute(entry.filename))\" />\n"
            }
        }
        xml += "</forScore>"
        return Data(xml.utf8)
    }

    private static func attribute(_ value: String) throws -> String {
        var escaped = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&apos;"
            case "\r": escaped += "&#13;"
            case "\n": escaped += "&#10;"
            case "\t": escaped += "&#9;"
            default:
                guard scalar.value >= 32, scalar.value != 0xFFFE, scalar.value != 0xFFFF else {
                    throw PlistError(message: "The setlist contains a character that cannot be represented in XML.")
                }
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    /// Bridging through NSArray can turn a mutable dictionary into NSDictionary.
    /// Encode the Foundation dictionary directly to preserve the class in .4ss files.
    #if canImport(ObjectiveC)
    @objc(VoltiArchivedSetlistRow)
    #endif
    private final class ArchivedRow: NSObject, NSSecureCoding {
        static var supportsSecureCoding: Bool { true }
        private let values: NSMutableDictionary

        init(_ fields: [String: Any]) { values = NSMutableDictionary(dictionary: fields) }
        required init?(coder: NSCoder) { nil }
        override var classForKeyedArchiver: AnyClass? { NSMutableDictionary.self }
        func encode(with coder: NSCoder) { values.encode(with: coder) }
    }
}
