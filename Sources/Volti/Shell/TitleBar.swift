import SwiftUI

enum TitleBarMetrics {
    static let height: CGFloat = 44
    static let buttonWidth: CGFloat = 56
    static let capsuleSpacing: CGFloat = 14
    static let edgeInset: CGFloat = 10
    static let topInset: CGFloat = 0
    static let readerClearance: CGFloat = height + 10
    static let iconSize: CGFloat = 23
}

struct TitleBar: View {
    var body: some View {
        HStack(spacing: TitleBarMetrics.capsuleSpacing) {
            HStack(spacing: 0) {
                ScoresButton()
                MenuButton(menu: .bookmarks, symbol: "book", label: "Bookmarks", identifier: "toolbar.bookmarks") { BookmarksMenu() }
                    .contextMenu { BookmarkShortcuts() }
                MenuButton(menu: .setlists, symbol: SetlistsGlyph.symbol, label: "Setlists", identifier: "toolbar.setlists") { SetlistsMenu() }
                    .contextMenu { SetlistShortcuts() }
                ServicesButton()
            }
            .padding(.horizontal, 2)
            .chromeCapsule()

            CentreCapsule()

            HStack(spacing: 0) {
                AnnotateButton()
                MenuButton(menu: .search, symbol: "magnifyingglass", label: "Search", identifier: "toolbar.search") { SearchPanel() }
                    .contextMenu { SearchShortcuts() }
                UtilityButton()
                MenuButton(menu: .tools, symbol: "case", label: "Tools", identifier: "toolbar.tools") { ToolsMenu() }
                    .contextMenu { ToolShortcuts() }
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
        glyph
            .foregroundStyle(Theme.chrome.icon)
            .frame(width: TitleBarMetrics.buttonWidth, height: TitleBarMetrics.height)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var glyph: some View {
        if symbol == SetlistsGlyph.symbol {
            SetlistsGlyph()
                .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 22, height: 16)
        } else {
            Image(systemName: symbol).font(.system(size: TitleBarMetrics.iconSize, weight: weight))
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
                guard let model = tabs.active else { return }
                shell.dismissMenu()
                shell.present(.bookmark(BookmarkDraft(score: model.score, pageCount: model.physicalPageCount, page: model.physicalPage)))
            }
            .disabled(tabs.active == nil)
            Button(flagTitle, systemImage: "flag") {
                guard let model = tabs.active else { return }
                Task { await app.toggleFlag(on: model.score, page: model.physicalPage) }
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
            Button("Next Score", systemImage: "forward.end") { _ = tabs.active?.onFlip(.next, nil) }
                .disabled(tabs.active?.nextInQueue == nil)
            Button("Previous Score", systemImage: "backward.end") { _ = tabs.active?.onFlip(.previous, nil) }
                .disabled(tabs.active?.previousInQueue == nil)
        }
    }
}

/// forScore's touch-and-hold menu on the Search button.
private struct SearchShortcuts: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        let played = library.scores.filter { $0.lastOpenedAt != nil && $0.id != tabs.active?.score.id }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
        Section("Recently Played") {
            ForEach(played.prefix(5)) { score in
                Button(score.title, systemImage: "doc") { app.open(score) }
            }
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
            .contextMenu {
                Section("Cloud Storage") {
                    Button("Dropbox", systemImage: "shippingbox") { shell.present(.services) }
                    Button("Files", systemImage: "folder") { shell.showingImporter = true }
                }
            }
    }
}

private struct AnnotateButton: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button {
            shell.dismissMenu()
            tabs.active?.beginAnnotating()
        } label: { ChromeIcon(symbol: "scribble.variable") }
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
                Text(verbatim: "\(model.title), \(model.pageRangeLabel)")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.chrome.icon)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.85)
                    .accessibilityIdentifier("toolbar.title")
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
