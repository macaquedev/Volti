import GRDB

/// What tapping a page button does.
enum ButtonAction: String, Codable, CaseIterable, Identifiable {
    case metronome, tempo, pitch, nextScore, previousScore, partialTurn, fullTurn, goTo, openLink

    var id: String { rawValue }

    var category: Category {
        switch self {
        case .metronome: .metronome
        case .tempo: .tempo
        case .pitch: .pitch
        case .nextScore, .previousScore, .partialTurn, .fullTurn, .goTo: .navigation
        case .openLink: .link
        }
    }

    enum Category: String, CaseIterable, Identifiable {
        case metronome, tempo, pitch, navigation, link

        var id: String { rawValue }

        var title: String {
            switch self {
            case .metronome: "Metronome"
            case .tempo: "Change Tempo"
            case .pitch: "Pitch"
            case .navigation: "Navigation"
            case .link: "Open Link"
            }
        }

        var navigationActions: [ButtonAction] { self == .navigation ? [.nextScore, .previousScore, .partialTurn, .fullTurn, .goTo] : [] }
        var defaultAction: ButtonAction {
            switch self {
            case .metronome: .metronome
            case .tempo: .tempo
            case .pitch: .pitch
            case .navigation: .nextScore
            case .link: .openLink
            }
        }
    }

    var title: String {
        switch self {
        case .metronome: "Start/Stop Metronome"
        case .tempo: "Set Tempo"
        case .pitch: "Start/Stop Pitch"
        case .nextScore: "Next Score"
        case .previousScore: "Previous Score"
        case .partialTurn: "Partial Turns"
        case .fullTurn: "Full Turns"
        case .goTo: "Go To\u{2026}"
        case .openLink: "Open Link"
        }
    }

    var symbol: String {
        switch self {
        case .metronome: "metronome"
        case .tempo: "gauge.with.needle"
        case .pitch: "tuningfork"
        case .nextScore: "forward.end"
        case .previousScore: "backward.end"
        case .partialTurn: "square.lefthalf.filled"
        case .fullTurn: "square"
        case .goTo: "location"
        case .openLink: "safari"
        }
    }

    var needsValue: Bool { self == .tempo || self == .goTo || self == .openLink }
}

/// A tappable spot on a page. Coordinates are fractions of the page, origin top-left.
struct PageButton: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pageButton"

    var id: Int64?
    var scoreID: Int64
    var page: Int
    var x: Double
    var y: Double
    var action: ButtonAction
    var value: String
    var label: String
    var isRing: Bool

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
