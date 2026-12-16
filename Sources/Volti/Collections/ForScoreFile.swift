import Foundation

/// A standalone .4sc stores the Include Scores file dictionary directly as a binary plist.
enum ForScoreFile {
    static func data(filename: String, title: String, pdfData: Data, metadata: ForScoreMetadata? = nil) throws -> Data {
        let record = try fields(filename: filename, title: title, pdfData: pdfData, metadata: metadata)
        let plist = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        return try Gzip.compress(plist)
    }

    static func fields(filename: String, title: String, pdfData: Data?, placeholder: Bool = false,
                       metadata: ForScoreMetadata? = nil) throws -> [String: Any] {
        let pdf = placeholder ? Data() : pdfData
        guard let pdf, placeholder || !pdf.isEmpty else {
            throw PlistError(message: "No PDF data was supplied for “\(title)”.")
        }
        var record = try placeholder ? [:] : metadata?.fields(filename: filename) ?? [:]
        record["\(filename)|title"] = title
        record["pdfData"] = pdf
        return record
    }
}
