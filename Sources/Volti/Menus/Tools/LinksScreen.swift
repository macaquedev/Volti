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
        if let reader = tabs.active, let scoreID = reader.score.documentID {
            VStack(spacing: 0) {
                PlacementHeader(title: "Links",
                                about: "Links let you jump between two places in a score. On the left, tap where the blue circle should appear. On the right, tap where it should take you. Tap + to add another link or Save to return to your score.",
                                canAdd: source != nil && target != nil, horizontalInset: 10,
                                add: { commit(reader, scoreID: scoreID) },
                                save: { if commit(reader, scoreID: scoreID) { shell.dismissPanel() } })
                HStack(spacing: 28) {
                    PlacementPage(reader: reader, page: $sourcePage, point: $source, colour: .blue,
                                  existing: reader.linkSources(on: sourcePage))
                    PlacementPage(reader: reader, page: $targetPage, point: $target, colour: .orange,
                                  existing: reader.linkSources(on: targetPage))
                }
                .padding(.horizontal, 28).padding(.bottom, 20)
            }
            .background(Theme.panel.editorBackground.ignoresSafeArea())
            .onAppear {
                sourcePage = reader.physicalPage
                targetPage = reader.physicalPage
            }
        }
    }

    @discardableResult
    private func commit(_ reader: ReaderModel, scoreID: Int64) -> Bool {
        guard let source, let target else { return false }
        let link = PageLink(scoreID: scoreID, fromPage: sourcePage, fromX: source.x, fromY: source.y,
                            toPage: targetPage, toX: target.x, toY: target.y)
        guard reader.commit(.addLink(link)) else { return false }
        self.source = nil
        self.target = nil
        return true
    }
}
