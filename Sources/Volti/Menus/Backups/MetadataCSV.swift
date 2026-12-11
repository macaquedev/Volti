import Foundation

/// Spreadsheet round-trip of score metadata, matched on PDF filename when importing.
enum MetadataCSV {
    static let columns = ["Filename", "Title", "Composers", "Genres", "Tags", "Labels", "Reference",
                          "Rating", "Difficulty", "Duration", "Tempo", "Key"]

    static func export(_ scores: [Score]) -> String {
        let rows = scores.map { score in
            [score.filename, score.title, score.composer ?? "", score.genres ?? "", score.tags ?? "",
             score.labels ?? "", score.reference ?? "", score.rating == 0 ? "" : "\(score.rating)",
             score.difficulty == 0 ? "" : "\(score.difficulty)",
             score.durationSeconds.map(MetadataValues.formatDuration) ?? "",
             score.tempo.map(String.init) ?? "", score.musicalKey ?? ""]
        }
        return ([columns] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func writeExport(_ scores: [Score]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Volti Metadata.csv")
        try export(scores).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Returns updated copies of the scores named in the CSV.
    static func apply(_ text: String, to scores: [Score]) -> [Score] {
        let table = parse(text)
        guard let header = table.first else { return [] }
        let index = Dictionary(header.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        guard let filenameColumn = index["filename"] else { return [] }
        let byName = Dictionary(scores.map { ($0.filename.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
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
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?
        while let character = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }
            switch character {
            case "\"": quoted = true
            case ",": row.append(field); field = ""
            case "\n", "\r\n", "\r":
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            default: field.append(character)
            }
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }
}
