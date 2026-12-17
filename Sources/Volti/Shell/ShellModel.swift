import Foundation
import Observation
import SwiftUI

enum ShellSheet: Identifiable {
    case placeholder(String)
    case nowPlaying

    var id: String {
        switch self {
        case .placeholder(let name): "placeholder-\(name)"
        case .nowPlaying: "nowPlaying"
        }
    }
}

enum FindTarget: Equatable {
    case scores(root: Bool), bookmarks, setlists(Int64?), libraries
}

struct FindRequest: Equatable {
    let target: FindTarget
    let id = UUID()
}

@MainActor
@Observable
final class ShellModel {
    private static var autoHideOnNavigation: Bool {
        UserDefaults.standard.object(forKey: SettingsKeys.autoHideControls) as? Bool ?? true
    }

    // A restored page must get its final clearance on the first layout pass.
    var controlsVisible = !ShellModel.autoHideOnNavigation
    weak var linkedTrack: LinkedTrack?
    var audioFlipLocked: Bool {
        guard let linkedTrack else { return false }
        return linkedTrack.playing && linkedTrack.settings.locked
    }
    var libraryReveal: LibraryReveal?
    private(set) var findRequest: FindRequest?

    /// A Libraries card can cover a menu that's still mounted underneath.
    @discardableResult
    func requestFind() -> Bool {
        guard panels.sharing == nil, sheet == nil, !showingImporter, !showsDisplayOptions else { return false }
        let target: FindTarget
        if let panel = panels.panel {
            guard case .libraries = panel else { return false }
            target = .libraries
        } else {
            switch menu {
            case .scores: target = .scores(root: scoresMenu.path.isEmpty)
            case .bookmarks: target = .bookmarks
            case .setlists where !setlistsMenu.editingItems: target = .setlists(setlistsMenu.path.last?.id)
            default: return false
            }
        }
        findRequest = FindRequest(target: target)
        return true
    }

    var searchQuery = ""
    private var lastSearchClose: Date?
    private(set) var menus = ToolbarPresentation() {
        didSet {
            if oldValue.active == .search, menu != .search { lastSearchClose = Date() }
            if menu == .search, oldValue.active != .search, let lastSearchClose,
               Date().timeIntervalSince(lastSearchClose) > 60 { searchQuery = "" }
            DebugLog.write("menu \(menu.map { "\($0)" } ?? "closed")")
        }
    }

    var menu: ToolbarMenu? {
        get { menus.active }
        set { menus.show(newValue, docked: panels.usesDock) }
    }

    var dockedWidth: CGFloat { menus.sidebar != nil && panels.usesDock ? panels.sidebarWidth : 0 }
    // The tile stays on the last opened palette, independently of which
    // brush is drawing. A missing or deleted preset falls back to Layers.
    var annotationPaletteID: UUID?
    @ObservationIgnored private var restoreToolbar = false
    var showsDisplayOptions = false {
        didSet {
            DebugLog.write("displayOptions \(showsDisplayOptions ? "open" : "closed")")
            if oldValue, !showsDisplayOptions {
                withAnimation(Motion.chrome) { controlsVisible = restoreToolbar }
                restoreToolbar = false
            }
        }
    }
    var sheet: ShellSheet?
    var readerRequest: ReaderRequest?
    var showsScoreOptions = false
    @ObservationIgnored var titleMenuAnchor = CGRect.zero
    var showingImporter = false

    @ObservationIgnored let scoresMenu = ScoresMenuState()
    @ObservationIgnored let bookmarksMenu = BookmarksMenuState()
    @ObservationIgnored let setlistsMenu = SetlistsMenuState()
    @ObservationIgnored let panelState = PanelState()

    func hideControlsAfterNavigation(animated: Bool = true) {
        guard Self.autoHideOnNavigation else { return }
        withAnimation(animated ? Motion.chrome : nil) { controlsVisible = false }
    }

    func toggleControls() {
        withAnimation(Motion.chrome) { controlsVisible.toggle() }
    }

    func showDisplayOptionsFromToolbar(compact: Bool) {
        restoreToolbar = compact && controlsVisible
        showsDisplayOptions = true
    }

    func showDisplayOptionsFromPage(restoring beforeFirstTap: Bool?) {
        restoreToolbar = beforeFirstTap ?? controlsVisible
        withAnimation(Motion.chrome) { controlsVisible = true }
        showsDisplayOptions = true
    }

    func toggleMenu(_ target: ToolbarMenu) { menu = menu == target ? nil : target }

    func dismissForReading(keepingDock: Bool = true) {
        menus.dismissForReading(docked: keepingDock && panels.usesDock)
        showsScoreOptions = false
    }

    func present(_ target: ToolbarMenu) { menu = target }

    func dismissMenu() {
        menu = nil
        showsScoreOptions = false
    }
}
