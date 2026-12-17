import Foundation

/// Spreadsheet round-trip of score metadata, matched on PDF filename when importing.
enum MetadataCSV {
    static let columns = ["Filename", "Title", "Composers", "Genres", "Tags", "Labels", "Reference",
                          "Rating", "Difficulty", "Duration", "Tempo", "Key"]

    static func export(_ scores: [Score]) -> String {
        let rows = scores.filter { !$0.isBookmark }.map { score in
            [score.filename, score.title, score.composer ?? "", score.genres ?? "", score.tags ?? "",
             score.labels ?? "", score.reference ?? "", score.rating == 0 ? "" : "\(score.rating)",
             score.difficulty == 0 ? "" : "\(score.difficulty)",
             score.durationSeconds.map(MetadataValues.formatDuration) ?? "",
             score.tempo.map(String.init) ?? "", score.musicalKey ?? ""]
        }
        return ([columns] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Returns updated copies of the scores named in the CSV.
    static func apply(_ text: String, to scores: [Score]) -> [Score] {
        let table = DelimitedText.csv.parse(text)
        guard let header = table.first else { return [] }
        let index = Dictionary(header.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        guard let filenameColumn = index["filename"] else { return [] }
        let byName = Dictionary(scores.lazy.filter { !$0.isBookmark }.map { ($0.filename.lowercased(), $0) },
                                uniquingKeysWith: { first, _ in first })
        return table.dropFirst().compactMap { row in
            func value(_ column: String) -> String? {
                guard let position = index[column.lowercased()], position < row.count else { return nil }
                return row[position].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard filenameColumn < row.count, var score = byName[row[filenameColumn].lowercased()] else { return nil }
            if let title = value("Title")?.nilIfEmpty { score.title = title }
            if let composers = value("Composers") { score.composer = composers.nilIfEmpty }
            if let genres = value("Genres") { score.genres = genres.nilIfEmpty }
            if let tags = value("Tags") { score.tags = tags.nilIfEmpty }
            if let labels = value("Labels") { score.labels = labels.nilIfEmpty }
            if let reference = value("Reference") { score.reference = reference.nilIfEmpty }
            if let rating = value("Rating") { score.rating = min(5, max(0, Int(rating) ?? 0)) }
            if let difficulty = value("Difficulty") { score.difficulty = min(3, max(0, Int(difficulty) ?? 0)) }
            if let duration = value("Duration") { score.durationSeconds = MetadataValues.parseDuration(duration) }
            if let tempo = value("Tempo") { score.tempo = Int(tempo) }
            if let key = value("Key") { score.musicalKey = key.nilIfEmpty }
            return score
        }
    }

    private static func escape(_ field: String) -> String {
        // CSV punctuation is defined by scalar, even when Swift groups CRLF
        // or punctuation followed by a combining mark into one Character.
        guard field.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
    }
}
