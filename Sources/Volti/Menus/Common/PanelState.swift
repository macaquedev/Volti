import Foundation
import Observation
import SwiftUI

/// Work the reader owns; menus post it and the reader clears it once handled.
enum ReaderRequest: Equatable {
    case annotate
    case metronome
}

enum SettingsPage: Hashable {
    case root
    case faceGestures
}

enum MetadataTab: String, CaseIterable, Identifiable {
    case properties, setlists, audio, midi, libraries

    var id: String { rawValue }

    func isVisible(single: Bool, hasLibraries: Bool) -> Bool {
        switch self {
        case .audio: single
        case .libraries: hasLibraries
        default: true
        }
    }

    var title: String {
        switch self {
        case .properties: "Properties"
        case .setlists: "Setlists"
        case .audio: "Audio"
        case .midi: "MIDI"
        case .libraries: "Libraries"
        }
    }

    var symbol: String {
        switch self {
        case .properties: "info.circle"
        case .setlists: "music.note.list"
        case .audio: "hifispeaker"
        case .midi: "pianokeys"
        case .libraries: "books.vertical"
        }
    }
}

enum ShellPanel: Identifiable {
    case settings(SettingsPage)
    case backups
    case libraries
    case services
    case reflow
    case metadata(scoreIDs: [Int64], tab: MetadataTab)
    case bookmark(BookmarkDraft)
    case editButton(PageButton)
    case filters
    case setlistFilters
    case addToSetlist(scoreIDs: [Int64])
    case tool(ToolPanel)

    func animation(opening: Bool) -> Animation {
        if case .metadata = self { return opening ? Motion.metadataOpen : Motion.metadataClose }
        return Motion.sheet(opening: opening)
    }

    var dimsBackdrop: Bool {
        if case .services = self { return false }
        if case .tool(.piano) = self { return false }
        if case .tool(.record) = self { return false }
        return true
    }

    /// Full-screen page editors own the surface behind the status bar.
    var editorScheme: ColorScheme? {
        switch self {
        case .reflow: .light
        case .tool(.links), .tool(.buttons), .tool(.rearrange), .tool(.crop): .dark
        default: nil
        }
    }

    var isPageEditor: Bool {
        switch self {
        case .tool(.notes), .editButton: true
        default: editorScheme != nil
        }
    }

    var id: String {
        switch self {
        case .settings(let page): "settings-\(page)"
        case .backups: "backups"
        case .libraries: "libraries"
        case .services: "services"
        case .reflow: "reflow"
        case .metadata(let ids, _): "metadata-\(ids.map(String.init).joined(separator: ","))"
        case .bookmark(let draft): "bookmark-\(draft.id)"
        case .editButton(let button): "editButton-\(button.id ?? 0)"
        case .filters: "filters"
        case .setlistFilters: "setlistFilters"
        case .addToSetlist(let ids): "addToSetlist-\(ids.map(String.init).joined(separator: ","))"
        case .tool(let tool): "tool-\(tool.rawValue)"
        }
    }
}

enum ToolPanel: String, Identifiable {
    case store, scan, templates, piano, record, dashboard, links, buttons, rearrange, notes, crop, cue, devices, sync, support
    var id: String { rawValue }
}

@MainActor
@Observable
final class PanelState {
    struct ShareRequest {
        let source: ShareSource
        let printing: Bool
        var id: String { source.id }
    }
    var sharing: ShareRequest?
    @ObservationIgnored var canPresent: (ShellPanel) -> Bool = { _ in true }
    var isPresented: Bool { panel != nil || sharing != nil }
    var panel: ShellPanel? {
        didSet { DebugLog.write("panel \(panel?.id ?? "closed")") }
    }
    var windowWidth: CGFloat = 0
    var sidebarWidth = SidebarLayout.width(
        UserDefaults.standard.object(forKey: "menu.sidebarWidth.v2") as? CGFloat ?? SidebarLayout.standard
    ) {
        didSet { UserDefaults.standard.set(sidebarWidth, forKey: "menu.sidebarWidth.v2") }
    }
    var sidebarDocked = UserDefaults.standard.bool(forKey: "menu.sidebarDocked") {
        didSet { UserDefaults.standard.set(sidebarDocked, forKey: "menu.sidebarDocked") }
    }
    var allowsDock = true
    var librarySection: ToolbarMenu = .scores
    var usesDock: Bool { allowsDock && sidebarDocked && SidebarLayout.fits(width: sidebarWidth, in: windowWidth) }
    var scoreFilter = SetlistContentFilter()
    var lastMetadataTab: MetadataTab = .properties
}

extension ShellModel {
    var panels: PanelState { panelState }

    func prepareSecondary() {
        panels.allowsDock = false
        scoresMenu.persistsSelection = false
        scoresMenu.segment = .allScores
        setlistsMenu.persistsSelection = false
    }

    func present(_ panel: ShellPanel, keepingMenu: Bool = false) {
        guard panels.canPresent(panel) else { return }
        panels.sharing = nil
        withAnimation(panel.animation(opening: true)) { panels.panel = panel }
        // Publish the covering surface before dismissing Tools so the
        // status bar never transitions through the underlying page.
        if !keepingMenu { Motion.withoutAnimation { menu = nil } }
    }

    func showShare(_ source: ShareSource, keepingMenu: Bool = false, printing: Bool = false) {
        if !keepingMenu { Motion.withoutAnimation { menu = nil } }
        withAnimation(Motion.sheetOpen) { panels.sharing = .init(source: source, printing: printing) }
    }

    func dismissPanel() {
        if panels.sharing != nil {
            withAnimation(Motion.sheetClose) { panels.sharing = nil }
        } else {
            switch panels.panel {
            case .tool(.links), .tool(.buttons), .tool(.crop): hideControlsAfterNavigation()
            default: break
            }
            withAnimation(panels.panel?.animation(opening: false)) { panels.panel = nil }
        }
    }

    func showMetadata(for scores: [Score]) {
        let ids = scores.compactMap(\.id)
        guard !ids.isEmpty else { return }
        present(.metadata(scoreIDs: ids, tab: panels.lastMetadataTab), keepingMenu: true)
    }

    func request(_ request: ReaderRequest) {
        if request == .annotate { dismissForReading() }
        else { menu = nil }
        panels.sharing = nil
        panels.panel = nil
        readerRequest = request
    }
}
