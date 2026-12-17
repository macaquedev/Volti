import GRDB

/// What tapping a page button does.
enum ButtonAction: String, Codable, CaseIterable, Identifiable {
    case metronome, tempo, seekAudio, playAudio, pitch, midi, note, nextScore, previousScore, partialTurn, fullTurn, goTo, openLink

    var id: String { rawValue }

    var category: Category {
        switch self {
        case .metronome: .metronome
        case .tempo: .tempo
        case .seekAudio: .seekAudio
        case .playAudio: .playAudio
        case .midi: .midi
        case .note: .note
        case .pitch: .pitch
        case .nextScore, .previousScore, .partialTurn, .fullTurn, .goTo: .navigation
        case .openLink: .link
        }
    }

    enum Category: String, CaseIterable, Identifiable {
        case metronome, tempo, seekAudio, playAudio, pitch, midi, note, navigation, link

        var id: String { rawValue }

        var title: String {
            switch self {
            case .metronome: "Metronome"
            case .tempo: "Change Tempo"
            case .seekAudio: "Seek Audio"
            case .playAudio: "Play/Pause Audio"
            case .midi: "MIDI"
            case .note: "Note"
            case .pitch: "Pitch"
            case .navigation: "Navigation"
            case .link: "Open Link"
            }
        }

        var actions: [ButtonAction] { ButtonAction.allCases.filter { $0.category == self } }
    }

    var title: String {
        switch self {
        case .metronome: "Start/Stop Metronome"
        case .tempo: "Set Tempo"
        case .seekAudio, .playAudio, .midi, .note: category.title
        case .pitch: "Start/Stop Pitch"
        case .nextScore: "Next Score"
        case .previousScore: "Previous Score"
        case .partialTurn: "Partial Turns"
        case .fullTurn: "Full Turns"
        case .goTo: "Go To..."
        case .openLink: "Open Link"
        }
    }

    var symbol: String {
        switch self {
        case .metronome: "metronome"
        case .tempo: "gauge.with.needle"
        case .seekAudio: "clock"
        case .playAudio: "playpause"
        case .note: "note.text"
        case .pitch: "tuningfork"
        case .midi: "pianokeys"
        case .nextScore: "forward.end"
        case .previousScore: "backward.end"
        case .partialTurn: "square.slash"
        case .fullTurn: "square"
        case .goTo: "location"
        case .openLink: "safari"
        }
    }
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

extension LibraryModel {
    /// A deleted score or bookmark must not silently redirect to the first page.
    func buttonItem(_ destination: ButtonDestination) -> (score: Score, bookmark: PageBookmark?, page: Int)? {
        guard var target = score(id: destination.scoreID) else { return nil }
        var bookmark: PageBookmark?
        if let bookmarkID = destination.bookmarkID {
            // Picking an Item beneath its parent must open the same bounded
            // entry as picking it directly from the library.
            guard let item = bookmarks.first(where: { $0.scoreID == destination.scoreID && $0.id == bookmarkID }),
                  let child = entry(for: item), child.isItemBookmark else { return nil }
            bookmark = item
            target = child
        }
        guard let page = destination.page(in: 0..<max(0, target.pageCount)) else { return nil }
        // A Page opens its parent. Items and ordinary scores use relative pages.
        return (target, bookmark, target.readerStartPage + page)
    }
}
