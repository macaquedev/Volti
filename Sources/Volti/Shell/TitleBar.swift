import SwiftUI

struct TitleBar: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ScoresButton()
                MenuButton(menu: .bookmarks, symbol: "book", label: "Bookmarks", identifier: "toolbar.bookmarks") { BookmarksMenu() }
                MenuButton(menu: .setlists, symbol: "list.bullet", label: "Setlists", identifier: "toolbar.setlists") { SetlistsMenu() }
            }
            .chromeCapsule()

            Spacer(minLength: 0)
            CentreGroup(showsExtras: sizeClass == .regular)
            Spacer(minLength: 0)

            HStack(spacing: 0) {
                MenuButton(menu: .search, symbol: "magnifyingglass", label: "Search", identifier: "toolbar.search") { SearchPanel() }
                MenuButton(menu: .audio, symbol: "metronome", label: "Metronome", identifier: "toolbar.metronome") { MetronomePanel() }
                MenuButton(menu: .tools, symbol: "briefcase", label: "Tools", identifier: "toolbar.tools") { ToolsMenu() }
            }
            .chromeCapsule()
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }
}

private struct MenuButton<Content: View>: View {
    let menu: ToolbarMenu
    let symbol: String
    let label: String
    let identifier: String
    @ViewBuilder let content: () -> Content
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.menu = shell.menu == menu ? nil : menu } label: {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .frame(width: 48, height: 44)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .popover(isPresented: shell.isPresented(menu), arrowEdge: .top) {
            content().menuPopoverSize()
        }
    }
}

private struct ScoresButton: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        MenuButton(menu: .scores, symbol: "music.note", label: "Scores", identifier: "toolbar.scores") { ScoresMenu() }
            .contextMenu {
                Button("Go Back", systemImage: "arrow.uturn.backward") { tabs.goBack() }
                    .disabled(tabs.history.isEmpty)
                Button("Now Playing", systemImage: "list.bullet") { shell.present(.scores) }
                Button("Import", systemImage: "square.and.arrow.down") { shell.showingImporter = true }
            }
    }
}

private struct CentreGroup: View {
    let showsExtras: Bool
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        HStack(spacing: 0) {
            Button { shell.showsDisplayOptions.toggle() } label: {
                Image(systemName: "circle.grid.3x3").font(.system(size: 18)).frame(width: 48, height: 44)
            }
            .accessibilityLabel("Display Options")
            .accessibilityIdentifier("toolbar.displayOptions")
            if showsExtras, tabs.active != nil {
                Button { shell.sheet = .placeholder("Annotate") } label: {
                    Image(systemName: "pencil.tip.crop.circle").font(.system(size: 18)).frame(width: 40, height: 44)
                }
                .accessibilityLabel("Annotate")
                .accessibilityIdentifier("toolbar.annotate")
            }
            if let model = tabs.active {
                TitleText(model: model)
                TitleMenu(model: model)
            } else {
                Text("Volti").font(.headline).frame(minWidth: 160)
                Color.clear.frame(width: 8)
            }
        }
        .chromeCapsule()
        .frame(maxWidth: 560)
    }
}

private struct TitleText: View {
    let model: ReaderModel
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.sheet = .properties(model.score) } label: {
            VStack(spacing: 1) {
                Text(model.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(minWidth: 120, maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("toolbar.title")
    }

    private var subtitle: String {
        let page = "p. \(model.currentPage + 1) of \(max(model.pageCount, 1))"
        guard let composer = model.score.composer, !composer.isEmpty else { return page }
        return "\(composer) · \(page)"
    }
}
