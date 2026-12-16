import Foundation

/// The three wheel columns use numeric rows, but stored keys use conventional notation.
struct MusicalKey: Equatable {
    static let columns = [["-", "C", "D", "E", "F", "G", "A", "B"], ["", "♯", "♭"], ["", "m"]]
    var rows = [0, 0, 0]

    init() {}

    init?(_ text: String) {
        if text.isEmpty || text == "-" { return }
        guard let first = text.first, let tonic = Self.columns[0].firstIndex(of: first.uppercased()), tonic > 0 else { return nil }
        var rest = text.dropFirst()
        rows[0] = tonic
        switch rest.first {
        case "♯", "#": rows[1] = 1; rest.removeFirst()
        case "♭", "b": rows[1] = 2; rest.removeFirst()
        default: break
        }
        switch rest.trimmingCharacters(in: .whitespaces).lowercased() {
        case "", "major": break
        case "m", "minor": rows[2] = 1
        default: return nil
        }
    }

    var text: String { rows[0] == 0 ? "" : zip(Self.columns, rows).map { $0[$1] }.joined() }

    private static let accidentals = [1, 2, 0]

    /// The archive represents accidentals in flat, natural, sharp order.
    /// Its final digit distinguishes major (0) from minor (1).
    init?(archiveCode code: Int) {
        guard (100...721).contains(code), code % 10 <= 1,
              let accidental = Self.accidentals.firstIndex(of: (code / 10) % 10) else { return nil }
        rows = [code / 100, accidental, code % 10]
    }

    var archiveCode: Int? {
        rows[0] == 0 ? nil : 100 * rows[0] + 10 * Self.accidentals[rows[1]] + rows[2]
    }

    var longName: String {
        guard rows[0] != 0 else { return "" }
        let tonic = Self.columns[0][rows[0]] + Self.columns[1][rows[1]]
        return tonic + (rows[2] == 0 ? " major" : " minor")
    }
}
