import SwiftUI

struct TabBar: View {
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
        .onTapGesture { tabs.activate(model.id) }
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tab.chip")
    }
}
