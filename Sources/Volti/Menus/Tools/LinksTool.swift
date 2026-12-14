import SwiftUI

struct LinksTool: View {
    @Environment(TabsModel.self) private var tabs
    @State private var sourcePage = 0
    @State private var targetPage = 0
    @State private var source: CGPoint?
    @State private var target: CGPoint?

    var body: some View {
        if let reader = tabs.active, let scoreID = reader.score.id {
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    picker(reader, page: $sourcePage, point: $source, colour: .blue, caption: "Tap to place the link")
                    picker(reader, page: $targetPage, point: $target, colour: .orange, caption: "Tap to place the destination")
                }
                .padding(.horizontal, 20).padding(.top, 8)
                PillTextButton(title: "Add Link", isEnabled: source != nil && target != nil, isProminent: true) {
                    guard let source, let target else { return }
                    reader.addLink(PageLink(scoreID: scoreID, fromPage: sourcePage, fromX: source.x, fromY: source.y,
                                            toPage: targetPage, toX: target.x, toY: target.y))
                    self.source = nil
                    self.target = nil
                }
                .accessibilityIdentifier("menu.links.add")
                List(reader.links) { link in
                    HStack {
                        Image(systemName: "link").foregroundStyle(Theme.panel.accent)
                        Text("Page \(link.fromPage + 1) to page \(link.toPage + 1)").foregroundStyle(Theme.panel.primaryText)
                        Spacer()
                        Button("Delete", systemImage: "trash", role: .destructive) { reader.deleteLink(link) }
                            .labelStyle(.iconOnly).foregroundStyle(Theme.status.destructive)
                    }
                    .panelListRow()
                }
                .darkPanelList()
            }
            .onAppear {
                sourcePage = reader.currentPage
                targetPage = reader.currentPage
            }
        }
    }

    private func picker(_ reader: ReaderModel, page: Binding<Int>, point: Binding<CGPoint?>, colour: Color, caption: String) -> some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    PageThumbnail(score: reader.score, page: page.wrappedValue, size: proxy.size)
                    if let p = point.wrappedValue {
                        Circle().fill(colour).overlay(Circle().stroke(.white, lineWidth: 2)).frame(width: 26, height: 26)
                            .position(x: p.x * proxy.size.width, y: p.y * proxy.size.height)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    point.wrappedValue = CGPoint(x: min(1, max(0, value.location.x / proxy.size.width)),
                                                 y: min(1, max(0, value.location.y / proxy.size.height)))
                })
            }
            .frame(maxWidth: .infinity).aspectRatio(0.77, contentMode: .fit)
            HStack {
                Button { page.wrappedValue = max(0, page.wrappedValue - 1) } label: { Image(systemName: "chevron.left") }
                Text("p. \(page.wrappedValue + 1) of \(reader.pageCount)").font(.system(size: 14)).foregroundStyle(Theme.panel.secondaryText)
                Button { page.wrappedValue = min(reader.pageCount - 1, page.wrappedValue + 1) } label: { Image(systemName: "chevron.right") }
            }
            .foregroundStyle(Theme.panel.accent)
            Text(caption).font(.system(size: 12)).foregroundStyle(Theme.panel.secondaryText)
        }
    }
}
