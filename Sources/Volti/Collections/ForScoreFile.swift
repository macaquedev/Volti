import Foundation

/// A standalone .4sc stores the Include Scores file dictionary directly as a binary plist.
struct ForScoreFile: Sendable {
    let pdf: Data
    var metadata: ForScoreMetadata? = nil
    var buttons: [ForScoreButton] = []

    func data(filename: String, title: String) throws -> Data {
        let record = try fields(filename: filename, title: title)
        let plist = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        return try Gzip.compress(plist)
    }

    func fields(filename: String, title: String) throws -> [String: Any] {
        guard !pdf.isEmpty else {
            throw PlistError(message: "No PDF data was supplied for “\(title)”.")
        }
        var record = try metadata?.fields(filename: filename) ?? [:]
        record["\(filename)|title"] = title
        record["pdfData"] = pdf
        try ForScoreButton.write(buttons, to: &record, filename: filename)
        return record
    }
}
