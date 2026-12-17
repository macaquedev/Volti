import SwiftUI

struct PanelHost: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @Environment(\.panelScheme) private var panelScheme
    @State private var delivery: ShareDelivery?

    var body: some View {
        ZStack {
            if let panel = shell.panels.panel, panel.dimsBackdrop {
                Theme.panel.scrim
                    .ignoresSafeArea()
                    .onTapGesture {
                        if case .metadata = panel { return }
                        if case .tool(.scan) = panel { return }
                        if case .tool(.notes) = panel { return }
                        if case .bookmark(let draft) = panel, draft.isSaving { return }
                        shell.dismissPanel()
                    }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if let panel = shell.panels.panel {
                content(for: panel)
                    .environment(\.colorScheme, panel.editorScheme ?? panelScheme)
                    .id(panel.id)
                    .zIndex(1)
                    .transition(.move(edge: .bottom))
            }
            if let request = shell.panels.sharing {
                Theme.panel.scrim
                    .ignoresSafeArea()
                    .onTapGesture { shell.dismissPanel() }
                    .accessibilityHidden(true)
                    .zIndex(2)
                    .transition(.opacity)
                ShareSheetFrame(abovePanel: shell.panels.panel != nil) {
                    ShareSheet(source: request.source, delivery: $delivery, close: shell.dismissPanel,
                               printing: request.printing)
                }
                .id(request.id)
                .zIndex(3)
                .transition(.move(edge: .bottom))
            }
        }
        .background(ShareDeliveryPresenter(delivery: $delivery))
    }

    @ViewBuilder
    private func content(for panel: ShellPanel) -> some View {
        switch panel {
        case .settings(let page):
            CenteredCard(width: 470, height: 843) { SettingsPanel(initialPage: page) }
                .offset(y: -4)
        case .libraries:
            CenteredCard(width: 580, height: 660) { LibrariesPanel() }
        case .backups:
            CenteredCard(width: 580, height: 660) { BackupsPanel(delivery: $delivery) }
                .ignoresSafeArea(.container)
        case .bookmark(let draft):
            CenteredCard(width: 580, height: 660, respectsKeyboard: true) { BookmarkCard(draft: draft) }
                .ignoresSafeArea(.container)
        case .filters:
            CenteredCard(width: 580, height: 658) { SetlistFiltersCard(target: .scores) }
        case .addToSetlist(let ids):
            CenteredCard(width: 580, height: 660) { AddToSetlistCard(scoreIDs: ids) }
                .ignoresSafeArea(.container)
        case .setlistFilters:
            CenteredCard(width: 580, height: 658) { SetlistFiltersCard(target: .setlistContents) }
        case .reflow:
            ReflowScreen()
        case .tool(.notes):
            NotesTool()
                .ignoresSafeArea(.container)
        case .tool(.rearrange):
            RearrangeScreen()
        case .tool(.crop):
            CropScreen()
        case .tool(.links):
            LinksScreen()
        case .tool(.buttons):
            ButtonsScreen()
        case .editButton(let button):
            CenteredCard(width: 470, height: 874, respectsKeyboard: true) { ButtonsScreen(editing: button) }
                .ignoresSafeArea(.container)
        case .tool(.dashboard):
            DashboardScreen()
        case .tool(.piano):
            PianoTool()
        case .tool(.scan):
            CenteredCard(width: 580, height: 700) { ScanTool().cardPage() }
        case .tool(.templates):
            CenteredCard(width: 580, height: 658) { TemplatesTool().cardPage() }
                .ignoresSafeArea(.container)
        case .tool(.record):
            RecordTool()
        case .tool(let tool):
            CenteredCard(width: 580, height: 700) { ToolPanelView(tool: tool) }
        case .services:
            ServicesScreen()
        case .metadata(let ids, let tab):
            MetadataPanel(scores: ids.compactMap { library.score(id: $0) }, library: library, initialTab: tab)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}

/// Bottom sheet inset from the screen edges, as forScore's share sheet.
struct ShareSheetFrame<Content: View>: View {
    let abovePanel: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            content()
                .frame(maxWidth: .infinity)
                .frame(height: proxy.size.height * 0.54 + (abovePanel ? 10 : 22))
                .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                .padding(.horizontal, 44)
                .padding(.bottom, 7)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .panelSurface()
    }
}
