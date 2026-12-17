import Foundation

enum ShortcutSection: String, CaseIterable {
    case navigation = "Navigation"
    case library = "Library"
    case edit = "Edit"
    case audio = "Audio"
    case tabs = "Tabs"
    case utilities = "Utilities"
    case tools = "Tools"
    case linksAndButtons = "Links & Buttons"
    case reflow = "Reflow"
    case automation = "Automation (Volti Pro)"
}

/// Every action forScore lets you bind in Page Turners & Shortcuts, in its order.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case previousPage, nextPage, partialTurns, previousScore, nextScore, goBack
    case scores, bookmarks, setlists, search, filters, refresh, nowPlaying, importScores, share, printScore, showInLibrary, closeScore
    case metadata, annotate, newBookmark, flagPage
    case playAudio, pauseAudio, rewindAudio, record
    case newTab, closeTab, previousTab, nextTab
    case toggleMetronome, pitch, tuner, piano
    case tools, perform, cue, links, buttons, rearrange, notes, crop, toggleTracking
    case selectControl, activateControl
    case reflow, autoscroll
    case copyLink, showAllLinks

    static let askMenu: [Self] = [
        .search, .perform, .metadata, .annotate, .links, .buttons, .rearrange, .crop, .pitch, .piano, .newBookmark
    ]

    var id: String { rawValue }

    var section: ShortcutSection {
        switch self {
        case .previousPage, .nextPage, .partialTurns, .previousScore, .nextScore, .goBack: .navigation
        case .scores, .bookmarks, .setlists, .search, .filters, .refresh, .nowPlaying, .importScores, .share, .printScore, .showInLibrary, .closeScore: .library
        case .metadata, .annotate, .newBookmark, .flagPage: .edit
        case .playAudio, .pauseAudio, .rewindAudio, .record: .audio
        case .newTab, .closeTab, .previousTab, .nextTab: .tabs
        case .toggleMetronome, .pitch, .tuner, .piano: .utilities
        case .tools, .perform, .cue, .links, .buttons, .rearrange, .notes, .crop, .toggleTracking: .tools
        case .selectControl, .activateControl: .linksAndButtons
        case .reflow, .autoscroll: .reflow
        case .copyLink, .showAllLinks: .automation
        }
    }

    var isPageTurn: Bool {
        switch self {
        case .previousPage, .nextPage, .partialTurns: true
        default: false
        }
    }

    var allowedDuringPerformance: Bool { isPageTurn || self == .perform }

    /// Greyed out in forScore: not available for the current library or score.
    var isAvailable: Bool {
        if self == .reflow { return UserDefaults.standard.bool(forKey: SettingsKeys.reflow) }
        if self == .notes { return UserDefaults.standard.bool(forKey: SettingsKeys.legacyNotes) }
        return ![.autoscroll,
                 .toggleTracking, .selectControl, .activateControl, .copyLink, .showAllLinks].contains(self)
    }

    var title: String {
        switch self {
        case .importScores: "Import"
        case .printScore: "Print"
        case .closeScore: "Close"
        case .toggleMetronome: "Toggle Metronome"
        case .showInLibrary: "Show In Library"
        case .nowPlaying: "Now Playing"
        case .newBookmark: "New Bookmark"
        case .flagPage: "Flag Page"
        case .playAudio: "Play Audio"
        case .pauseAudio: "Pause Audio"
        case .rewindAudio: "Rewind Audio"
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .previousTab: "Previous Tab"
        case .nextTab: "Next Tab"
        case .toggleTracking: "Toggle Tracking"
        case .selectControl: "Select Control"
        case .activateControl: "Activate Control"
        case .copyLink: "Copy Link"
        case .showAllLinks: "Show All Links"
        case .previousPage: "Previous Page"
        case .nextPage: "Next Page"
        case .partialTurns: "Partial Turns"
        case .previousScore: "Previous Score"
        case .nextScore: "Next Score"
        case .goBack: "Go Back"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    var symbol: String {
        switch self {
        case .previousPage: "arrow.left.square"
        case .nextPage: "arrow.right.square"
        case .partialTurns: "square.slash"
        case .previousScore: "backward.end"
        case .nextScore: "forward.end"
        case .goBack: "arrow.uturn.backward"
        case .scores: "music.note"
        case .bookmarks: "book"
        case .setlists: "line.3.horizontal"
        case .search: "magnifyingglass"
        case .filters: "line.3.horizontal.decrease.circle"
        case .refresh: "arrow.clockwise"
        case .nowPlaying: "list.number"
        case .importScores: "square.and.arrow.down"
        case .share: "square.and.arrow.up"
        case .printScore: "printer.fill"
        case .showInLibrary: "doc.text.magnifyingglass"
        case .closeScore: "xmark"
        case .metadata: "info.circle"
        case .annotate: "signature"
        case .newBookmark: "bookmark"
        case .flagPage: "flag"
        case .playAudio: "play.circle"
        case .pauseAudio: "pause.circle"
        case .rewindAudio: "backward.circle.fill"
        case .record: "mic"
        case .newTab: "plus.rectangle.on.rectangle"
        case .closeTab: "minus.rectangle.on.rectangle"
        case .previousTab: "arrow.left.to.line"
        case .nextTab: "arrow.right.to.line"
        case .toggleMetronome: "metronome"
        case .pitch: "tuningfork"
        case .tuner: "safari"
        case .piano: "pianokeys.inverse"
        case .tools: "briefcase"
        case .perform: "arrow.up.left.and.arrow.down.right"
        case .cue: "circle.dashed"
        case .links: "link"
        case .buttons: "arrow.up.circle"
        case .rearrange: "square.grid.3x3"
        case .notes: "text.page"
        case .crop: "crop"
        case .toggleTracking: "gauge.with.needle"
        case .selectControl: "arrow.triangle.2.circlepath.circle"
        case .activateControl: "checkmark.circle"
        case .reflow: "arrowshape.turn.up.right"
        case .autoscroll: "playpause"
        case .copyLink: "point.topleft.down.curvedto.point.bottomright.up"
        case .showAllLinks: "list.bullet.rectangle.portrait"
        }
    }

    var defaultBindings: [KeyBinding] {
        typealias K = KeyBinding
        switch self {
        case .previousPage: return [K.arrowLeft, K.arrowUp, K.pageUp, K(" ")]
        case .nextPage: return [K.arrowRight, K.arrowDown, K.pageDown, K("\r")]
        case .scores: return [K.command("o")]
        case .bookmarks: return [K.command("b")]
        case .setlists: return [K.command("l")]
        case .search: return [K.command("f")]
        case .filters: return [K.command("f", shift: true)]
        case .refresh: return [K.command("r")]
        case .importScores: return [K.command("i")]
        case .share: return [K.command("s")]
        case .printScore: return [K.command("p")]
        case .showInLibrary: return [K.command("o", shift: true)]
        case .closeScore: return [K("\u{1B}")]
        case .metadata: return [K.command("e")]
        case .annotate: return [K.command("a")]
        case .newTab: return [K.command("t")]
        case .closeTab: return [K.command("w")]
        case .previousTab: return [K("\t", flags: .shift)]
        case .nextTab: return [K("\t")]
        case .toggleMetronome: return [K.command("m")]
        case .copyLink: return [K("c", flags: [.command, .alternate, .control])]
        case .showAllLinks: return [K("c", flags: [.command, .alternate, .control, .shift])]
        default: return []
        }
    }
}
