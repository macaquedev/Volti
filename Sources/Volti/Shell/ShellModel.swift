import Foundation
import Observation
import SwiftUI

enum ToolbarMenu: Hashable {
    case scores, bookmarks, setlists, search, audio, tools
}

enum ShellSheet: Identifiable {
    case faceSettings
    case properties(Score)
    case placeholder(String)
    case nowPlaying

    var id: String {
        switch self {
        case .faceSettings: "face"
        case .properties(let score): "properties-\(score.id ?? 0)"
        case .placeholder(let name): "placeholder-\(name)"
        case .nowPlaying: "nowPlaying"
        }
    }
}

@MainActor
@Observable
final class ShellModel {
    var controlsVisible = true
    weak var linkedTrack: LinkedTrack?
    var audioFlipLocked: Bool {
        guard let linkedTrack else { return false }
        return linkedTrack.playing && linkedTrack.settings.locked
    }
    var searchQuery = ""
    private var lastSearchClose: Date?
    var menu: ToolbarMenu? {
        didSet {
            if oldValue == .search, menu != .search { lastSearchClose = Date() }
            if menu == .search, oldValue != .search, let lastSearchClose,
               Date().timeIntervalSince(lastSearchClose) > 60 { searchQuery = "" }
            DebugLog.write("menu \(menu.map { "\($0)" } ?? "closed")")
        }
    }
    var showsDisplayOptions = false {
        didSet {
            DebugLog.write("displayOptions \(showsDisplayOptions ? "open" : "closed")")
            if oldValue, !showsDisplayOptions {
                withAnimation(Motion.chrome) { controlsVisible = false }
            }
        }
    }
    var sheet: ShellSheet? { didSet { routeLegacySheet() } }
    var readerRequest: ReaderRequest?
    var showsScoreOptions = false
    var choosingSetlist = false
    @ObservationIgnored var titleMenuAnchor = CGRect.zero
    var showingImporter = false

    @ObservationIgnored let scoresMenu = ScoresMenuState()
    @ObservationIgnored let bookmarksMenu = BookmarksMenuState()
    @ObservationIgnored let setlistsMenu = SetlistsMenuState()
    @ObservationIgnored let panelState = PanelState()

    func toggleControls() {
        withAnimation(Motion.chrome) { controlsVisible.toggle() }
    }

    func showDisplayOptionsFromPage() {
        withAnimation(Motion.chrome) { controlsVisible = true }
        showsDisplayOptions = true
    }

    func isPresented(_ target: ToolbarMenu) -> Binding<Bool> {
        if presentsOutsidePopover(target) { return .constant(false) }
        return Binding(
            get: { self.menu == target },
            set: { presented in
                if presented { self.menu = target } else if self.menu == target { self.menu = nil }
            })
    }

    func present(_ target: ToolbarMenu) { menu = target }

    func dismissMenu() {
        menu = nil
        showsScoreOptions = false
    }
}
