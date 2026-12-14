import SwiftUI

enum TitleBarMetrics {
    static let height: CGFloat = 44
    static let buttonWidth: CGFloat = 55
    static let capsuleSpacing: CGFloat = 12
    static let edgeInset: CGFloat = 10
    static let topInset: CGFloat = 8
    static let readerClearance: CGFloat = topInset + height + 2
    static let iconSize: CGFloat = 23
}

struct TitleBar: View {
    var body: some View {
        HStack(spacing: TitleBarMetrics.capsuleSpacing) {
            HStack(spacing: 0) {
                ScoresButton()
                MenuButton(menu: .bookmarks, symbol: "book", label: "Bookmarks", identifier: "toolbar.bookmarks") { BookmarksMenu() }
                MenuButton(menu: .setlists, symbol: "line.3.horizontal", weight: .semibold, label: "Setlists", identifier: "toolbar.setlists") { SetlistsMenu() }
                ServicesButton()
            }
            .padding(.horizontal, 2)
            .chromeCapsule()

            Spacer(minLength: 0)
            CentreCapsule()
            Spacer(minLength: 0)

            HStack(spacing: 0) {
                AnnotateButton()
                MenuButton(menu: .search, symbol: "magnifyingglass", label: "Search", identifier: "toolbar.search") { SearchPanel() }
                UtilityButton()
                MenuButton(menu: .tools, symbol: "case", label: "Tools", identifier: "toolbar.tools") { ToolsMenu() }
            }
            .padding(.horizontal, 2)
            .chromeCapsule()
        }
        .padding(.horizontal, TitleBarMetrics.edgeInset)
        .padding(.top, TitleBarMetrics.topInset)
    }
}

private struct ChromeIcon: View {
    let symbol: String
    var weight: Font.Weight = .regular

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: TitleBarMetrics.iconSize, weight: weight))
            .foregroundStyle(Theme.chrome.icon)
            .frame(width: TitleBarMetrics.buttonWidth, height: TitleBarMetrics.height)
            .contentShape(Rectangle())
    }
}

private struct MenuButton<Content: View>: View {
    let menu: ToolbarMenu
    let symbol: String
    var weight: Font.Weight = .regular
    let label: String
    let identifier: String
    @ViewBuilder let content: () -> Content
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.menu = shell.menu == menu ? nil : menu } label: { ChromeIcon(symbol: symbol, weight: weight) }
            .buttonStyle(.plain)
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
        Button { shell.menu = shell.menu == .scores ? nil : .scores } label: {
            HalfNoteShape()
                .stroke(Theme.chrome.icon, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 17, height: 25)
                .frame(width: TitleBarMetrics.buttonWidth, height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scores")
        .accessibilityIdentifier("toolbar.scores")
        .popover(isPresented: shell.isPresented(.scores), arrowEdge: .top) {
            ScoresMenu().menuPopoverSize()
        }
        .contextMenu {
            Button("Go Back", systemImage: "arrow.uturn.backward") { tabs.goBack() }
                .disabled(tabs.history.isEmpty)
            Button("Import", systemImage: "square.and.arrow.down") { shell.showingImporter = true }
        }
    }
}

private struct ServicesButton: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button {
            shell.dismissMenu()
            shell.present(.services)
        } label: { ChromeIcon(symbol: "cloud") }
            .buttonStyle(.plain)
            .accessibilityLabel("Services")
            .accessibilityIdentifier("toolbar.services")
    }
}

private struct AnnotateButton: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button {
            shell.dismissMenu()
            tabs.active?.beginAnnotating()
        } label: { ChromeIcon(symbol: "scribble.variable", weight: .medium) }
            .buttonStyle(.plain)
            .disabled(tabs.active == nil)
            .accessibilityLabel("Annotate")
            .accessibilityIdentifier("toolbar.annotate")
    }
}

private struct UtilityButton: View {
    @Environment(ShellModel.self) private var shell
    @Environment(AudioToolsModel.self) private var audio

    var body: some View {
        Button { shell.menu = shell.menu == .audio ? nil : .audio } label: { ChromeIcon(symbol: audio.utility.symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(audio.utility.title)
            .accessibilityIdentifier("toolbar.metronome")
    }
}

private struct CentreCapsule: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        HStack(spacing: 0) {
            Button { shell.showsDisplayOptions.toggle() } label: {
                Image(systemName: "circle.grid.3x3.circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.chrome.icon)
                    .frame(width: 44, height: TitleBarMetrics.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Display Options")
            .accessibilityIdentifier("toolbar.displayOptions")

            if let model = tabs.active {
                Text(verbatim: "\(model.title), p. \(model.currentPage + 1) of \(max(model.pageCount, 1))")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.chrome.icon)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 2)
                    .accessibilityIdentifier("toolbar.title")
                TitleMenu(model: model)
            } else {
                Text("Volti")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.leading, 2)
                    .accessibilityIdentifier("toolbar.title")
                Color.clear.frame(width: 44, height: TitleBarMetrics.height)
            }
        }
        .padding(.horizontal, 4)
        .chromeCapsule()
        .layoutPriority(1)
    }
}
