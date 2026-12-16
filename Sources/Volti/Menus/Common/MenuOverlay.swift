import SwiftUI

/// Hosts the forScore-style sidebars, full-screen menus and modal panels above the reader chrome.
struct MenuOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var shownMenu: ToolbarMenu?
    private static let toolsWidth: CGFloat = 240

    var body: some View {
        ZStack {
            if showsScrim {
                Theme.panel.scrim
                    .ignoresSafeArea()
                    .onTapGesture { shell.dismissMenu() }
                    .accessibilityLabel("Close menu")
                    .accessibilityIdentifier("menu.dismiss")
                    .transition(.opacity)
                    .zIndex(1)
            }
            if isLeftSidebar {
                LeftSidebar(width: shell.panels.sidebarWidth) { leftContent }
                    .ignoresSafeArea(.keyboard, edges: shell.panels.panel == nil ? [] : .bottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.offset(x: -shell.panels.sidebarWidth))
                    .zIndex(1)
            }
            if shell.menu == .tools {
                ToolsMenu()
                    .frame(width: Self.toolsWidth)
                    .frame(maxHeight: .infinity)
                    .background(Theme.panel.toolsSidebar.ignoresSafeArea())
                    .panelSurface()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.offset(x: Self.toolsWidth))
                    .zIndex(1)
            }
            if shell.menu == .search {
                SearchPanel()
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }
            PanelHost().zIndex(3)
        }
        .animation(menuAnimation, value: shell.menu)
        .onChange(of: shell.menu) { _, menu in shownMenu = menu }
        .task { await app.performLibraryHousekeeping() }
    }

    private var isLeftSidebar: Bool {
        switch shell.menu {
        case .scores, .bookmarks, .setlists: true
        default: false
        }
    }

    private var showsScrim: Bool {
        (isLeftSidebar && !shell.panels.sidebarDocked) || shell.menu == .tools
    }

    private var menuAnimation: Animation {
        switch (shownMenu, shell.menu) {
        case (_, .search): Motion.sheetOpen
        case (.search, _): Motion.sheetClose
        case (_, nil): Motion.sidebarClose
        default: Motion.sidebarOpen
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
            .background(Theme.panel.sidebar.ignoresSafeArea())
            .panelSurface()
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

    private var bottomInset: CGFloat {
        if case .tool(.piano) = shell.panels.panel { return PianoTool.dockedHeight }
        return 0
    }

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            content
                .frame(width: proxy.size.width - inset, height: proxy.size.height, alignment: .top)
                .frame(height: max(proxy.size.height - bottomInset, 0), alignment: .top)
                .clipped()
                .padding(.leading, inset)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
            .ignoresSafeArea(.container, edges: bottomInset == 0 ? .bottom : [])
            .animation(Motion.sidebar(opening: inset > 0), value: inset)
            .animation(.easeInOut(duration: 0.25), value: bottomInset)
    }
}
