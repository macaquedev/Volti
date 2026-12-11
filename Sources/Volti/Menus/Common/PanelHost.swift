import SwiftUI

struct PanelHost: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        if let panel = shell.panels.panel {
            content(for: panel)
                .id(panel.id)
        }
    }

    @ViewBuilder
    private func content(for panel: ShellPanel) -> some View {
        switch panel {
        case .settings(let page):
            CenteredCard(width: 470, height: 835, onDismiss: shell.dismissPanel) { SettingsPanel(initialPage: page) }
        case .backups:
            CenteredCard(width: 580, height: 650, onDismiss: shell.dismissPanel) { BackupsPanel() }
        case .bookmark(let draft):
            CenteredCard(width: 580, height: 650, onDismiss: shell.dismissPanel) { BookmarkCard(draft: draft) }
        case .filters:
            CenteredCard(width: 520, height: 700, onDismiss: shell.dismissPanel) { FiltersCard() }
        case .tool(let tool):
            CenteredCard(width: 580, height: 700, onDismiss: shell.dismissPanel) { ToolPanelView(tool: tool) }
        case .services:
            ServicesScreen()
                .environment(\.colorScheme, .dark)
                .transition(.opacity)
        case .metadata(let ids, let tab):
            BottomSheetFrame(onDismiss: shell.dismissPanel) { MetadataPanel(scoreIDs: ids, initialTab: tab) }
        }
    }
}

/// Near-full-screen sheet rising from the bottom, as forScore's metadata panel.
struct BottomSheetFrame<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .bottom) {
            PanelPalette.dim
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 36, topTrailingRadius: 36, style: .continuous)
                        .fill(PanelPalette.card)
                        .ignoresSafeArea(edges: .bottom))
                .padding(.top, 18)
                .transition(.move(edge: .bottom))
        }
        .environment(\.colorScheme, .dark)
    }
}
