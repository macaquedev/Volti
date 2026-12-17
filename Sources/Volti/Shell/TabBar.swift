import SwiftUI

private struct TabLayout {
    static let height: CGFloat = 40
    static let spacing: CGFloat = 12
    let width: CGFloat
    let lastWidth: CGFloat
    let newWidth: CGFloat
    let compact: Bool

    init(available: CGFloat, count: Int) {
        compact = count > 2
        let room = available - 2 * TitleBarMetrics.edgeInset - CGFloat(count) * Self.spacing
        // The last full-size tab absorbs whole-point rounding. Beyond the
        // minimum width the row scrolls, including the button at the end.
        let slots = CGFloat(count + (compact ? 0 : 1))
        let space = room - (compact ? Self.height : 0)
        width = max(140, floor(space / slots))
        let last = max(width, space - width * (slots - 1))
        lastWidth = compact ? last : width
        newWidth = compact ? Self.height : last
    }
}

struct TabBar: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        GeometryReader { geometry in
            let layout = TabLayout(available: geometry.size.width, count: tabs.tabs.count)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: TabLayout.spacing) {
                        ForEach(tabs.tabs) { tab in
                            TabChip(model: tab, isActive: tab.id == tabs.activeID)
                                .frame(width: tab.id == tabs.tabs.last?.id ? layout.lastWidth : layout.width)
                                .padding(.leading, tab.id == tabs.tabs.first?.id ? TitleBarMetrics.edgeInset : 0)
                                .id(tab.id)
                        }
                        newTab(layout)
                            .padding(.trailing, TitleBarMetrics.edgeInset)
                            .id("new")
                    }
                    .frame(height: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onChange(of: tabs.activeID, initial: true) { _, selection in
                    guard let selection else { return }
                    if selection == tabs.tabs.last?.id {
                        proxy.scrollTo("new", anchor: .trailing)
                    } else {
                        proxy.scrollTo(selection)
                    }
                }
            }
        }
        .dropDestination(for: ScoreTransfer.self) { items, _ in
            let scores = items.compactMap { $0.resolve(in: app) }
            for score in scores { app.open(score, inNewTab: true) }
            return !scores.isEmpty
        }
    }

    private func newTab(_ layout: TabLayout) -> some View {
        Button { app.perform(.newTab) } label: {
            Group {
                if layout.compact {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                } else {
                    Text("New Tab")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.chrome.text.opacity(0.5))
                }
            }
            .frame(width: layout.newWidth, height: TabLayout.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.chrome.text)
        .accessibilityLabel("New Tab")
        .accessibilityIdentifier("tab.new")
        .modifier(TabSurface(active: false))
    }
}

private struct TabChip: View {
    let model: ReaderModel
    let isActive: Bool
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        let canClose = tabs.tabs.count > 1
        ZStack(alignment: .leading) {
            Button { tabs.activate(model.id) } label: {
                // Center when possible, then borrow space on the right before truncating.
                let title = Text(model.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                ViewThatFits(in: .horizontal) {
                    title.fixedSize().padding(.horizontal, canClose ? 38 : 10)
                    title.padding(.leading, canClose ? 38 : 10).padding(.trailing, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity)
                .frame(height: TabLayout.height)
                .contentShape(Rectangle())
            }
            .foregroundStyle(Theme.chrome.text.opacity(isActive ? 1 : 0.5))
            .accessibilityIdentifier("tab.chip")
            .accessibilityAddTraits(isActive ? .isSelected : [])
            if canClose {
                Button { tabs.closeUserTab(model.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: TabLayout.height, height: TabLayout.height)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Theme.chrome.icon.opacity(isActive ? 1 : 0.3))
                .accessibilityLabel("Close tab")
                .accessibilityIdentifier("tab.close")
            }
        }
        .buttonStyle(.plain)
        .modifier(TabSurface(active: isActive))
    }
}

private struct TabSurface: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: shape)
                .overlay {
                    if !active { shape.fill(.black.opacity(0.073)).allowsHitTesting(false) }
                }
        } else {
            content
                .background(active ? Theme.chrome.capsule : .ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Theme.chrome.divider))
        }
    }
}
