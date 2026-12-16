import SwiftUI

struct PanelHost: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        ZStack {
            if let panel = shell.panels.panel, panel.dimsBackdrop {
                Theme.panel.scrim
                    .ignoresSafeArea()
                    .onTapGesture(perform: shell.dismissPanel)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
            if let panel = shell.panels.panel {
                content(for: panel)
                    .id(panel.id)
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
        case .tool(.share):
            ShareSheetFrame { ShareSheet() }
        case .tool(.piano):
            PianoTool()
                .panelSurface()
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
            BottomSheetFrame { MetadataPanel(scoreIDs: ids, initialTab: tab) }
        }
    }
}

/// Near-full-screen sheet rising from the bottom, as forScore's metadata panel.
struct BottomSheetFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .bottom) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous)
                        .fill(Theme.panel.card)
                        .ignoresSafeArea(edges: .bottom))
                .padding(.top, 18)
        }
        .panelSurface()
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
