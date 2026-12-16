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
    case properties, setlists, audio, midi

    var id: String { rawValue }

    var title: String {
        switch self {
        case .properties: "Properties"
        case .setlists: "Setlists"
        case .audio: "Audio"
        case .midi: "MIDI"
        }
    }

    var symbol: String {
        switch self {
        case .properties: "info.circle"
        case .setlists: "music.note.list"
        case .audio: "hifispeaker"
        case .midi: "pianokeys"
        }
    }
}

enum ShellPanel: Identifiable {
    case settings(SettingsPage)
    case backups
    case services
    case share(Score)
    case metadata(scoreIDs: [Int64], tab: MetadataTab)
    case bookmark(BookmarkDraft)
    case filters
    case setlistFilters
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

    var id: String {
        switch self {
        case .settings(let page): "settings-\(page)"
        case .backups: "backups"
        case .services: "services"
        case .share(let score): "share-\(score.id ?? 0)"
        case .metadata(let ids, _): "metadata-\(ids.map(String.init).joined(separator: ","))"
        case .bookmark(let draft): "bookmark-\(draft.id)"
        case .filters: "filters"
        case .setlistFilters: "setlistFilters"
        case .tool(let tool): "tool-\(tool.rawValue)"
        }
    }
}

enum ToolPanel: String, Identifiable {
    case store, scan, templates, piano, record, dashboard, links, buttons, rearrange, crop, cue, devices, sync, support
    var id: String { rawValue }
}

@MainActor
@Observable
final class PanelState {
    static let minimumSidebarWidth: CGFloat = 320
    static let maximumSidebarWidth: CGFloat = 640

    var panel: ShellPanel? {
        didSet { DebugLog.write("panel \(panel?.id ?? "closed")") }
    }
    var sidebarWidth: CGFloat = UserDefaults.standard.object(forKey: "menu.sidebarWidth.v2") as? CGFloat ?? 420 {
        didSet { UserDefaults.standard.set(sidebarWidth, forKey: "menu.sidebarWidth.v2") }
    }
    var sidebarDocked = UserDefaults.standard.bool(forKey: "menu.sidebarDocked") {
        didSet { UserDefaults.standard.set(sidebarDocked, forKey: "menu.sidebarDocked") }
    }
    var scoreFilter = ScoreFilter()
    var lastMetadataTab: MetadataTab = .properties
}

extension ShellModel {
    var panels: PanelState { panelState }

    func present(_ panel: ShellPanel, keepingMenu: Bool = false) {
        if !keepingMenu { Motion.withoutAnimation { menu = nil } }
        withAnimation(panel.animation(opening: true)) { panels.panel = panel }
    }

    func dismissPanel() {
        withAnimation(panels.panel?.animation(opening: false)) { panels.panel = nil }
    }

    func showMetadata(for scores: [Score]) {
        let ids = scores.compactMap(\.id)
        guard !ids.isEmpty else { return }
        let tab = ids.count == 1 ? panels.lastMetadataTab : .properties
        present(.metadata(scoreIDs: ids, tab: tab), keepingMenu: true)
    }

    func request(_ request: ReaderRequest) {
        menu = nil
        panels.panel = nil
        readerRequest = request
    }

    /// Sidebar and full-screen menus are drawn by `MenuOverlay`, never as title-bar popovers.
    func presentsOutsidePopover(_ target: ToolbarMenu) -> Bool {
        switch target {
        case .scores, .bookmarks, .setlists, .search, .tools: true
        case .audio: false
        }
    }

    func routeLegacySheet() {
        switch sheet {
        case .properties(let score):
            sheet = nil
            showMetadata(for: [score])
        case .faceSettings:
            sheet = nil
            panels.panel = .settings(.faceGestures)
        case .placeholder, .nowPlaying, nil:
            break
        }
    }
}
