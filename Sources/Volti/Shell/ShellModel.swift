import Foundation
import Observation
import SwiftUI

enum ToolbarMenu: Hashable {
    case scores, bookmarks, setlists, services, search, audio, tools
}

enum ShellSheet: Identifiable {
    case faceSettings
    case properties(Score)
    case placeholder(String)

    var id: String {
        switch self {
        case .faceSettings: "face"
        case .properties(let score): "properties-\(score.id ?? 0)"
        case .placeholder(let name): "placeholder-\(name)"
        }
    }
}

@MainActor
@Observable
final class ShellModel {
    var controlsVisible = true
    var menu: ToolbarMenu? {
        didSet { DebugLog.write("menu \(menu.map { "\($0)" } ?? "closed")") }
    }
    var showsDisplayOptions = false {
        didSet { DebugLog.write("displayOptions \(showsDisplayOptions ? "open" : "closed")") }
    }
    var sheet: ShellSheet?
    var showingImporter = false

    @ObservationIgnored let scoresMenu = ScoresMenuState()
    @ObservationIgnored let bookmarksMenu = BookmarksMenuState()
    @ObservationIgnored let setlistsMenu = SetlistsMenuState()

    func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
    }

    func isPresented(_ target: ToolbarMenu) -> Binding<Bool> {
        Binding(
            get: { self.menu == target },
            set: { presented in
                if presented { self.menu = target } else if self.menu == target { self.menu = nil }
            })
    }

    func present(_ target: ToolbarMenu) { menu = target }

    func dismissMenu() { menu = nil }
}
