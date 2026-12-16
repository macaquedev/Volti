import SwiftUI

struct PanelHost: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ZStack {
            if let panel = shell.panels.panel, panel.dimsBackdrop {
                Theme.panel.scrim
                    .ignoresSafeArea()
                    .onTapGesture {
                        if case .tool(.scan) = panel { return }
                        shell.dismissPanel()
                    }
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if let panel = shell.panels.panel {
                content(for: panel)
                    .id(panel.id)
                    .zIndex(1)
                    .transition(.move(edge: .bottom))
            }
        }
    }

    @ViewBuilder
    private func content(for panel: ShellPanel) -> some View {
        switch panel {
        case .settings(let page):
            CenteredCard(width: 470, height: 843) { SettingsPanel(initialPage: page) }
                .offset(y: -4)
        case .backups:
            CenteredCard(width: 580, height: 650) { BackupsPanel() }
        case .bookmark(let draft):
            CenteredCard(width: 580, height: 650) { BookmarkCard(draft: draft) }
        case .filters:
            CenteredCard(width: 580, height: 658) { SetlistFiltersCard(target: .scores) }
        case .setlistFilters:
            CenteredCard(width: 580, height: 658) { SetlistFiltersCard(target: .setlistContents) }
        case .tool(.rearrange):
            RearrangeScreen()
                .panelSurface()
        case .tool(.crop):
            CropScreen()
                .panelSurface()
        case .tool(.links):
            LinksScreen()
                .panelSurface()
        case .tool(.buttons):
            ButtonsScreen()
                .panelSurface()
        case .tool(.dashboard):
            DashboardScreen()
                .panelSurface()
        case .share(let score):
            ShareSheetFrame { ShareSheet(score: score) }
        case .tool(.piano):
            PianoTool()
                .panelSurface()
        case .tool(.scan):
            CenteredCard(width: 580, height: 700) { ScanTool().cardPage() }
        case .tool(.templates):
            CenteredCard(width: 580, height: 656) { TemplatesTool().cardPage() }
        case .tool(.record):
            RecordTool()
                .panelSurface()
        case .tool(let tool):
            CenteredCard(width: 580, height: 700) { ToolPanelView(tool: tool) }
        case .services:
            ServicesScreen()
                .panelSurface()
        case .metadata(let ids, let tab):
            MetadataPanel(scores: ids.compactMap { library.score(id: $0) }, library: library, initialTab: tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.panel.card)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous))
                .ignoresSafeArea(.container, edges: .bottom)
                .panelSurface()
        }
    }
}

/// Bottom sheet inset from the screen edges, as forScore's share sheet.
struct ShareSheetFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            content()
                .frame(maxWidth: .infinity)
                .frame(height: proxy.size.height * 0.54)
                .background(Theme.panel.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                .padding(.horizontal, 44)
                .padding(.bottom, 20)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .panelSurface()
    }
}
