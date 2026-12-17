import Foundation

/// Shared reader for metadata backups and bookmark indexes. Parse scalars so
/// a combining mark adjacent to a delimiter cannot hide the column boundary.
enum DelimitedText: String, Sendable {
    case csv, tsv

    func parse(_ text: String) -> [[String]] {
        let separator: Unicode.Scalar = switch self {
        case .csv: ","
        case .tsv: "\t"
        }
        enum State { case unquoted, quoted, afterQuote }
        var state = State.unquoted
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""

        func finishRow() {
            row.append(field)
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
            field = ""
        }

        var input = text.unicodeScalars[...]
        if input.first == "\u{FEFF}" { input.removeFirst() }
        while let scalar = input.popFirst() {
            if state == .quoted {
                if scalar == "\"" { state = .afterQuote }
                else { field.unicodeScalars.append(scalar) }
                continue
            }
            // Reject malformed quoting even after a valid record, since it
            // can move values between rows or change their meaning.
            switch scalar {
            case "\"":
                if state == .afterQuote { field.append("\"") }
                else if !field.isEmpty { return [] }
                state = .quoted
            case separator:
                row.append(field)
                field = ""
                state = .unquoted
            case "\n", "\r":
                if scalar == "\r", input.first == "\n" { input.removeFirst() }
                finishRow()
                state = .unquoted
            default:
                guard state == .unquoted else { return [] }
                field.unicodeScalars.append(scalar)
            }
        }
        guard state != .quoted else { return [] }
        finishRow()
        return rows
    }
}
