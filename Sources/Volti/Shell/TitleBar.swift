import SwiftUI

enum TitleBarMetrics {
    static let height: CGFloat = 44
    static let buttonWidth: CGFloat = 55
    static let capsuleSpacing: CGFloat = 14
    static let edgeInset: CGFloat = 10
    static let topInset: CGFloat = 0
    static let readerClearance: CGFloat = height + 10
    static let iconSize: CGFloat = 23
}

struct TitleBar: View {
    @AppStorage(SettingsKeys.popUpMenus) private var popUpMenus = true
    @AppStorage("setting.toolbar.leading") private var leadingTool: Tool = .services
    @AppStorage("setting.toolbar.trailing") private var trailingTool: Tool = .annotate
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Group {
            if app.isSecondaryWindow { SecondaryTitleBar() } else { primary }
        }
        .padding(.horizontal, TitleBarMetrics.edgeInset)
        .padding(.top, TitleBarMetrics.topInset)
    }

    private var primary: some View {
        let compact = shell.panels.windowWidth - shell.dockedWidth < 740
        // Four 55 pt controls and two 4 pt insets retain the 228 pt capsule.
        let inset: CGFloat = compact ? 3 : 4
        return HStack(spacing: compact ? 12 : TitleBarMetrics.capsuleSpacing) {
            HStack(spacing: 0) {
                ScoresButton(popUpMenus: popUpMenus)
                MenuButton(menu: .bookmarks, symbol: "book", label: "Bookmarks", identifier: "toolbar.bookmarks")
                    .titleBarPopUp(popUpMenus) { BookmarkShortcuts() }
                MenuButton(menu: .setlists, symbol: SetlistsGlyph.symbol, label: "Setlists", identifier: "toolbar.setlists")
                    .titleBarPopUp(popUpMenus) { SetlistShortcuts() }
                if !compact { TitleToolButton(tool: $leadingTool, popUpMenus: popUpMenus) }
            }
            .padding(.horizontal, inset)
            .chromeCapsule()

            CentreCapsule()

            HStack(spacing: 0) {
                if !compact { TitleToolButton(tool: $trailingTool, popUpMenus: popUpMenus) }
                MenuButton(menu: .search, symbol: "magnifyingglass", label: "Search", identifier: "toolbar.search")
                    .titleBarPopUp(popUpMenus) { SearchShortcuts() }
                UtilityButton()
                MenuButton(menu: .tools, symbol: "case", label: "Tools", identifier: "toolbar.tools")
                    .titleBarPopUp(popUpMenus) { ToolShortcuts() }
            }
            .padding(.horizontal, inset)
            .chromeCapsule()
        }
    }
}

private extension View {
    // Remove the interaction when disabled so a hold can reach the ordinary button.
    @ViewBuilder
    func titleBarPopUp<Items: View>(_ enabled: Bool, @ViewBuilder items: @escaping () -> Items) -> some View {
        if enabled { contextMenu(menuItems: items) }
        else { self }
    }
}

private struct ChromeIcon: View {
    let symbol: String
    @AppStorage(IconWeight.key) private var iconWeight: IconWeight = .bold

    var body: some View {
        glyph
            .foregroundStyle(Theme.chrome.icon)
            .frame(width: TitleBarMetrics.buttonWidth, height: TitleBarMetrics.height)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var glyph: some View {
        if symbol == "music.note" {
            HalfNoteShape(weight: iconWeight)
                .stroke(style: StrokeStyle(lineWidth: iconWeight.strokeWidth, lineCap: .round))
                .frame(width: 13.5, height: 25)
                .offset(x: -0.5)
        } else if symbol == SetlistsGlyph.symbol {
            SetlistsGlyph()
                .stroke(style: StrokeStyle(lineWidth: iconWeight.strokeWidth, lineCap: .round))
                .frame(width: 24 - iconWeight.strokeWidth, height: iconWeight == .bold ? 16 : 15)
        } else {
            Image(systemName: symbol).font(.system(size: TitleBarMetrics.iconSize, weight: iconWeight.weight))
        }
    }
}

/// forScore's setlists glyph: three 24 pt bars, 8 pt apart, wider and airier than SF's line.3.horizontal.
private struct SetlistsGlyph: Shape {
    static let symbol = "line.3.horizontal"

    func path(in rect: CGRect) -> Path {
        Path { path in
            for row in 0..<3 {
                let y = rect.minY + rect.height * CGFloat(row) / 2
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
    }
}

private struct MenuButton: View {
    let menu: ToolbarMenu
    let symbol: String
    let label: String
    let identifier: String
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.toggleMenu(menu) } label: { ChromeIcon(symbol: symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}

private struct ScoresButton: View {
    let popUpMenus: Bool
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        Button { shell.toggleMenu(.scores) } label: {
            ChromeIcon(symbol: "music.note")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scores")
        .accessibilityIdentifier("toolbar.scores")
        .titleBarPopUp(popUpMenus) {
            Section("Scores") {
                Button("Go Back", systemImage: "arrow.uturn.backward") { tabs.goBack() }
                    .disabled(tabs.history.isEmpty)
                Button("Now Playing", systemImage: "list.number") { shell.sheet = .nowPlaying }
                Button("Import", systemImage: "square.and.arrow.down") { shell.showingImporter = true }
            }
        }
    }
}

/// forScore's touch-and-hold menu on the Bookmarks button.
private struct BookmarkShortcuts: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        Section("Bookmarks") {
            Button("New Bookmark", systemImage: "bookmark") {
                app.perform(.newBookmark)
            }
            .disabled(tabs.active == nil)
            Button(flagTitle, systemImage: "flag") {
                guard let model = tabs.active else { return }
                Task { [score = model.score, page = model.physicalPage] in
                    await app.toggleFlag(on: score, page: page)
                }
            }
            .disabled(tabs.active == nil)
        }
    }

    private var flagTitle: String {
        guard let model = tabs.active else { return "Flag Page" }
        return "\(model.isCurrentPageFlagged ? "Unflag" : "Flag") Page \(model.physicalPage + 1)"
    }
}

/// forScore's touch-and-hold menu on the Setlists button.
private struct SetlistShortcuts: View {
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        Section("Setlists") {
            Button("Next Score", systemImage: "forward.end") { tabs.advance(.next) }
                .disabled(!tabs.canAdvance(.next))
            Button("Previous Score", systemImage: "backward.end") { tabs.advance(.previous) }
                .disabled(!tabs.canAdvance(.previous))
        }
    }
}

/// forScore's touch-and-hold menu on the Search button.
private struct SearchShortcuts: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        let played = library.scores.recentlyPlayed(excluding: tabs.active?.score.id)
        Section("Recently Played") {
            ForEach(played) { score in
                Button(score.title, systemImage: "doc") { app.open(score) }
            }
        }
    }
}

private struct TitleToolButton: View {
    @Binding var tool: Tool
    let popUpMenus: Bool
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        Button(action: activate) {
            ChromeIcon(symbol: tool == .annotate ? "scribble.variable" : tool.symbol)
        }
        .buttonStyle(.plain)
        .disabled(tool.needsScore && tabs.active == nil)
        .accessibilityLabel(tool.title)
        .accessibilityIdentifier("toolbar.\(tool.rawValue)")
        .contextMenu {
            if popUpMenus && tool == .services {
                Section("Cloud Storage") {
                    Button("Dropbox", systemImage: "shippingbox") { shell.present(.services) }
                    Button("Files", systemImage: "folder") { shell.showingImporter = true }
                }
            }
            Section("Tool") {
                Menu("Customise", systemImage: "rectangle.2.swap") {
                    ForEach(Tool.toolbarChoices) { choice in
                        Button(choice.title, systemImage: choice.symbol) { tool = choice }
                    }
                }
            }
        }
    }

    private func activate() {
        switch tool {
        case .annotate:
            shell.dismissMenu()
            tabs.active?.beginAnnotating()
        case .services:
            shell.dismissMenu()
            shell.present(.services)
        default:
            runTool(tool, in: app)
        }
    }
}

private struct UtilityButton: View {
    @Environment(ShellModel.self) private var shell
    @Environment(AudioToolsModel.self) private var audio

    var body: some View {
        Button { shell.toggleMenu(.audio) } label: { ChromeIcon(symbol: audio.utility.symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(audio.utility.title)
            .accessibilityIdentifier("toolbar.metronome")
    }
}

private struct CentreCapsule: View {
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        HStack(spacing: 0) {
            DisplayOptionsButton()

            if let placeholder = tabs.placeholderTitle {
                Text(verbatim: "\(placeholder), p. 1 of 1")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.chrome.icon)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("toolbar.title")
                Spacer(minLength: 4)
                Image(systemName: "chevron.down.circle")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.chrome.icon)
                    .frame(width: 44, height: TitleBarMetrics.height)
            } else if let model = tabs.active {
                ScoreTitle(model: model)
                Spacer(minLength: 4)
                TitleMenu(model: model)
            } else {
                Text("Volti")
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.leading, 2)
                    .accessibilityIdentifier("toolbar.title")
                Spacer(minLength: 4)
                Color.clear.frame(width: 44, height: TitleBarMetrics.height)
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .chromeCapsule()
        .layoutPriority(1)
    }
}

private struct DisplayOptionsButton: View {
    var compact = false
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.showDisplayOptionsFromToolbar(compact: compact) } label: {
            Image(systemName: "circle.grid.3x3.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.chrome.icon)
                .frame(width: 44, height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Display Options")
        .accessibilityIdentifier("toolbar.displayOptions")
        .disabled(shell.dockedWidth > 0)
        .allowsHitTesting(tabs.placeholderTitle == nil)
        .accessibilityHidden(tabs.placeholderTitle != nil)
    }
}

private struct ScoreTitle: View {
    let model: ReaderModel
    var secondary = false
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.showMetadata(for: [model.score]) } label: {
            label
                .offset(x: secondary ? 0 : -2)
                .frame(height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("toolbar.metadata")
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(model.title)\(secondary ? " " : ", ")\(model.pageRangeLabel)")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.chrome.icon)
                .truncationMode(.middle)
                .minimumScaleFactor(0.65)
                .accessibilityIdentifier("toolbar.title")
            if let composer = model.score.composer, !composer.isEmpty {
                Text(verbatim: composer)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.chrome.secondaryText)
                    .accessibilityIdentifier("toolbar.composer")
            }
        }
        .lineLimit(1)
    }
}

private struct SecondaryTitleBar: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        HStack(spacing: 12) {
            Button { shell.present(shell.panels.librarySection) } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.chrome.icon)
                    .frame(width: 44, height: TitleBarMetrics.height)
                    .chromeCapsule()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My Library")
            .accessibilityIdentifier("toolbar.library")
            if let model = tabs.active {
                ScoreTitle(model: model, secondary: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if let model = tabs.active { TitleMenu(model: model) }
                DisplayOptionsButton(compact: true)
            }
            .padding(.horizontal, 2)
            .chromeCapsule()
        }
    }
}
