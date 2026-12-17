import SwiftUI

/// Hosts the forScore-style sidebars, full-screen menus and modal panels above the reader chrome.
struct MenuOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    let presentation: (ToolbarMenu?) -> MenuPresentation
    @State private var shownMenu: ToolbarMenu?
    private static let toolsWidth: CGFloat = 240

    var body: some View {
        ZStack {
            switch presentation(shell.menu) {
            case .sidebar:
                sidebarMenus
            case .floating:
                floatingMenu
                    .transition(.opacity)
                    .zIndex(1)
            case .fullscreen:
                leftContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.panel.sidebar.ignoresSafeArea())
                    .overlayPreferenceValue(FullscreenMenuActions.self) { actions in
                        actions
                            .padding(.trailing, 10)
                            .padding(.bottom, 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    }
                    .environment(\.menuPresentation, .fullscreen)
                    .panelSurface()
                    .transition(.move(edge: .bottom))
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

    @ViewBuilder
    private var sidebarMenus: some View {
        if showsScrim && tabs.editingAnnotations == nil {
            Theme.panel.lightScrim
                .ignoresSafeArea()
                .onTapGesture { shell.dismissMenu() }
                .accessibilityLabel("Close menu")
                .accessibilityIdentifier("menu.dismiss")
                .transition(.opacity)
                .zIndex(1)
        }
        if shell.menus.sidebar != nil {
            sidebar
                .ignoresSafeArea(.keyboard, edges: shell.panels.isPresented ? .bottom : [])
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.offset(x: -sidebarWidth))
                .zIndex(shell.panels.usesDock ? 0 : 1)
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
    }

    private var floatingMenu: some View {
        let tools = shell.menu == .tools
        let inset = TitleBarMetrics.edgeInset
        let top = TitleBarMetrics.topInset + TitleBarMetrics.height + 7.5
        let preferred = tools ? CGSize(width: Self.toolsWidth, height: ToolsMenu.floatingHeight)
                              : CGSize(width: SidebarLayout.standard, height: 900)
        return GeometryReader { proxy in
            let size = MenuPresentation.floatingSize(preferred: preferred, available: proxy.size, top: top, inset: inset)
            ZStack(alignment: tools ? .topTrailing : .topLeading) {
                // Only the paper below the toolbar dismisses the menu. Other
                // toolbar buttons can still switch directly to another card.
                Color.clear
                    .ignoresSafeArea(.container, edges: .bottom)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        shell.dismissMenu()
                        withAnimation(Motion.chrome) { shell.controlsVisible = false }
                    }
                    .accessibilityLabel("Close menu")
                    .accessibilityIdentifier("menu.dismiss")
                Group {
                    if tools { ToolsMenu(floating: true) }
                    else { leftContent }
                }
                .frame(width: size.width, height: size.height)
                .background(tools ? Color(uiColor: .tertiarySystemGroupedBackground) : Theme.panel.metadataBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.24), radius: 40, y: 12)
                .padding(.horizontal, inset)
                .environment(\.menuPresentation, .floating)
                .panelSurface()
            }
            .padding(.top, top)
        }
        .ignoresSafeArea(.keyboard, edges: shell.panels.isPresented ? .bottom : [])
    }

    private var sidebarWidth: CGFloat {
        app.isSecondaryWindow ? min(shell.panels.windowWidth, LibraryIndex.width + 376) : shell.panels.sidebarWidth
    }

    @ViewBuilder
    private var sidebar: some View {
        if app.isSecondaryWindow {
            SecondaryLibrary(width: sidebarWidth) { leftContent }
                .panelSurface()
        } else {
            // Keep the library mounted so a scrolled list returns to the same
            // place. It stays inert through discard, save and window resizing.
            let editing = tabs.editingAnnotations != nil
            LeftSidebar(width: sidebarWidth) { leftContent }
                .opacity(editing ? 0 : 1)
                .allowsHitTesting(!editing)
                .accessibilityHidden(editing)
                .overlay {
                    if let annotations = tabs.tiledAnnotations, let reader = tabs.active {
                        annotationSidebar(reader: reader, annotations: annotations)
                            .allowsHitTesting(!annotations.showsDiscardPrompt)
                            .accessibilityHidden(annotations.showsDiscardPrompt)
                    }
                }
        }
    }

    private func annotationSidebar(reader: ReaderModel, annotations: AnnotationModel) -> some View {
        Group {
            if let preset = tabs.tiledPreset {
                AnnotationToolPanel(annotations: annotations, preset: preset, tiled: true)
            } else {
                LayersPanel(reader: reader, annotations: annotations, tiled: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .trailing) {
            (tabs.tiledPreset == nil ? Theme.panel.hairline : Theme.annotationBar.hairline)
                .frame(width: 0.5).offset(x: 0.5)
                .ignoresSafeArea(.container, edges: .vertical)
                .allowsHitTesting(false)
        }
    }

    private var showsScrim: Bool {
        (shell.menus.sidebar != nil && !shell.panels.usesDock) || shell.menu == .tools
    }

    private var menuAnimation: Animation {
        if presentation(shell.menu ?? shownMenu) == .fullscreen { return Motion.sheet(opening: shell.menu != nil) }
        return switch (shownMenu, shell.menu) {
        case (_, .search): Motion.sheetOpen
        case (.search, _): Motion.sheetClose
        case (_, nil): Motion.sidebarClose
        default: Motion.sidebarOpen
        }
    }

    @ViewBuilder
    private var leftContent: some View {
        switch shell.menus.sidebar {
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

    let bottomInset: CGFloat

    private var inset: CGFloat { shell.dockedWidth }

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
