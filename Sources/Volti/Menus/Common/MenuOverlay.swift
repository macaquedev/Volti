import SwiftUI

/// Hosts the forScore-style sidebars, full-screen menus and modal panels above the reader chrome.
struct MenuOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell

    var body: some View {
        ZStack {
            sidebarLayer
            if shell.menu == .search {
                SearchPanel()
                    .transition(.opacity)
                    .zIndex(2)
            }
            PanelHost().zIndex(3)
        }
        .animation(.easeOut(duration: 0.25), value: shell.menu)
        .animation(.easeOut(duration: 0.2), value: shell.panels.panel?.id)
        .task { await app.performLibraryHousekeeping() }
    }

    @ViewBuilder
    private var sidebarLayer: some View {
        let panels = shell.panels
        switch shell.menu {
        case .scores, .bookmarks, .setlists:
            ZStack(alignment: .leading) {
                if !panels.sidebarDocked {
                    PanelPalette.dim
                        .ignoresSafeArea()
                        .onTapGesture { shell.dismissMenu() }
                        .accessibilityLabel("Close menu")
                        .accessibilityIdentifier("menu.dismiss")
                        .transition(.opacity)
                }
                LeftSidebar(width: panels.sidebarWidth) { leftContent }
                    .transition(.move(edge: .leading))
            }
            .zIndex(1)
        case .tools:
            ZStack(alignment: .trailing) {
                PanelPalette.dim
                    .ignoresSafeArea()
                    .onTapGesture { shell.dismissMenu() }
                    .accessibilityLabel("Close menu")
                    .accessibilityIdentifier("menu.dismiss")
                    .transition(.opacity)
                ToolsMenu()
                    .frame(width: 260)
                    .frame(maxHeight: .infinity)
                    .background(PanelPalette.toolsSidebar.ignoresSafeArea())
                    .environment(\.colorScheme, .dark)
                    .transition(.move(edge: .trailing))
            }
            .zIndex(1)
        case .search, .audio, nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var leftContent: some View {
        switch shell.menu {
        case .bookmarks: BookmarksMenu()
        case .setlists: SetlistsMenu()
        default: ScoresMenu()
        }
    }
}

private struct LeftSidebar<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(PanelPalette.sidebar.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
    }
}

extension AppModel {
    func performLibraryHousekeeping() async {
        do {
            try await store.purgeExpiredTrash()
        } catch {
            DebugLog.write("trash purge failed: \(error.localizedDescription)")
        }
        await BackupStore.shared.makeAutomaticBackupIfDue(from: store.dbQueue)
    }
}

/// Shrinks the reader beside a docked left sidebar instead of dimming it.
struct DockedSidebarInset: ViewModifier {
    @Environment(ShellModel.self) private var shell

    private var inset: CGFloat {
        switch shell.menu {
        case .scores, .bookmarks, .setlists: shell.panels.sidebarDocked ? shell.panels.sidebarWidth : 0
        default: 0
        }
    }

    func body(content: Content) -> some View {
        content
            .padding(.leading, inset)
            .animation(.easeOut(duration: 0.25), value: inset)
    }
}
