import SwiftUI

struct TabBar: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs.tabs) { tab in
                    TabChip(model: tab, isActive: tab.id == tabs.activeID)
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollClipDisabled()
        .dropDestination(for: ScoreTransfer.self) { items, _ in
            let scores = items.compactMap { $0.resolve(in: app) }
            for score in scores { app.open(score, inNewTab: true) }
            return !scores.isEmpty
        }
    }
}

private struct TabChip: View {
    let model: ReaderModel
    let isActive: Bool
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        HStack(spacing: 6) {
            Text(model.title).lineLimit(1).font(.subheadline.weight(isActive ? .semibold : .regular))
            Button("Close tab", systemImage: "xmark") { tabs.close(model.id) }
                .labelStyle(.iconOnly)
                .font(.caption.weight(.bold))
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab.close")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 240)
        .foregroundStyle(isActive ? Theme.chrome.activeTabText : Theme.chrome.text)
        .background(isActive ? AnyShapeStyle(Theme.chrome.accent) : AnyShapeStyle(Theme.chrome.capsule), in: Capsule())
        .contentShape(Capsule())
        .rowAction { tabs.activate(model.id) }
        .accessibilityIdentifier("tab.chip")
    }
}
