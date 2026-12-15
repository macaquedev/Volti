import SwiftUI

/// Full-screen link editor: two copies of the score side by side, one for where the link sits and
/// one for where it leads. Nothing is stored until + or Save.
struct LinksScreen: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var sourcePage = 0
    @State private var targetPage = 0
    @State private var source: CGPoint?
    @State private var target: CGPoint?

    var body: some View {
        if let reader = tabs.active, let scoreID = reader.score.id {
            VStack(spacing: 0) {
                PlacementHeader(title: "Links",
                                about: "Tap the left page where the link should sit and the right page where it should lead, then tap + to add another or Save. Tap a link dot while reading to jump; touch and hold it to delete.",
                                canAdd: source != nil && target != nil,
                                add: { commit(reader, scoreID: scoreID) },
                                save: { commit(reader, scoreID: scoreID); shell.dismissPanel() })
                HStack(spacing: 14) {
                    PlacementPage(reader: reader, page: $sourcePage, point: $source, colour: .blue,
                                  existing: reader.links.filter { $0.fromPage == sourcePage }.map { CGPoint(x: $0.fromX, y: $0.fromY) })
                    PlacementPage(reader: reader, page: $targetPage, point: $target, colour: .orange,
                                  existing: reader.links.filter { $0.fromPage == targetPage }.map { CGPoint(x: $0.fromX, y: $0.fromY) })
                }
                .padding(.horizontal, 14).padding(.bottom, 20)
            }
            .background(Theme.panel.card.ignoresSafeArea())
            .onAppear {
                sourcePage = reader.physicalPage
                targetPage = reader.physicalPage
            }
        }
    }

    private func commit(_ reader: ReaderModel, scoreID: Int64) {
        guard let source, let target else { return }
        reader.addLink(PageLink(scoreID: scoreID, fromPage: sourcePage, fromX: source.x, fromY: source.y,
                                toPage: targetPage, toX: target.x, toY: target.y))
        self.source = nil
        self.target = nil
    }
}
