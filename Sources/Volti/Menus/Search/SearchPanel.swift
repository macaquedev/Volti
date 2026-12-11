import SwiftUI

struct SearchPanel: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var query = ""
    @State private var documentQuery: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if let documentQuery, let model = tabs.active {
                DocumentSearchResults(model: model, query: documentQuery)
            } else {
                FindField(text: $query, prompt: "", identifier: "menu.search.field", focus: $isFocused)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 14)
                SearchResultsList(query: query) { documentQuery = query }
            }
        }
        .background(Theme.panel.sidebar.ignoresSafeArea())
        .panelSurface()
        .onAppear { isFocused = true }
    }

    private var header: some View {
        ZStack {
            Text(documentQuery.map { "\u{2018}\($0)\u{2019}" } ?? "Search")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
            HStack(spacing: 12) {
                if documentQuery != nil {
                    CircleIconButton(symbol: "chevron.left", label: "Back") { documentQuery = nil }
                        .accessibilityIdentifier("menu.search.back")
                }
                Spacer()
                SearchScopeMenu()
                CircleIconButton(symbol: "xmark", label: "Close") { shell.dismissMenu() }
                    .accessibilityIdentifier("menu.search.close")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
    }
}

enum SearchCategory: String, CaseIterable, Identifiable {
    case scores, composers, genres, tags, labels, setlists, bookmarks, actions

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .scores: "doc"
        case .composers: "signature"
        case .genres: "theatermasks"
        case .tags: "circle.grid.2x1"
        case .labels: "tag"
        case .setlists: "music.note.list"
        case .bookmarks: "book"
        case .actions: "bolt"
        }
    }

    var storageKey: String { "search.include.\(rawValue)" }

    var isIncluded: Bool { UserDefaults.standard.object(forKey: storageKey) as? Bool ?? true }
}

private struct SearchScopeMenu: View {
    @State private var revision = 0

    var body: some View {
        Menu {
            Section("Search Results") {
                ForEach(SearchCategory.allCases) { category in
                    Toggle(isOn: Binding(
                        get: { _ = revision; return category.isIncluded },
                        set: { UserDefaults.standard.set($0, forKey: category.storageKey); revision += 1 })
                    ) {
                        Label(category.title, systemImage: category.symbol)
                    }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.panel.control, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panel.controlOutline))
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityLabel("Search options")
        .accessibilityIdentifier("menu.search.settings")
    }
}

private struct SearchHit: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let subtitle: String?
    let action: () -> Void
}

private struct SearchResultsList: View {
    let query: String
    let onFindInDocument: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    private static let contentInset: CGFloat = 85

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var recent: [Score] {
        Array(library.scores.filter { $0.lastOpenedAt != nil }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            .prefix(settings.showRecentItems))
    }

    var body: some View {
        List {
            if trimmed.isEmpty {
                if !recent.isEmpty {
                    section("Recently Played") {
                        ForEach(recent) { plainRow($0, queue: recent) }
                    }
                }
                section("All Scores") {
                    ForEach(library.scoresByTitle) { plainRow($0, queue: library.scoresByTitle) }
                }
            } else {
                if tabs.active != nil {
                    section("This Document") {
                        hitRow(SearchHit(
                            id: "document", symbol: "doc.text.magnifyingglass",
                            title: "Find \u{2018}\(trimmed)\u{2019} in the current document\u{2026}", subtitle: nil,
                            action: onFindInDocument))
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("menu.search.findInDocument")
                    }
                }
                let hits = results
                section("Search Results") {
                    ForEach(hits) { hitRow($0) }
                    if hits.isEmpty {
                        Text("No results")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.panel.secondaryText)
                            .listRowSeparator(.hidden)
                            .panelListRow()
                    }
                }
            }
        }
        .darkPanelList()
        .contentMargins(.horizontal, Self.contentInset, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            PanelSectionHeader(title: title)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .panelSectionHeader(leading: Self.contentInset, background: Theme.panel.sidebar)
        }
        .listSectionSeparator(.hidden)
    }

    private func plainRow(_ score: Score, queue: [Score]) -> some View {
        Text(score.title)
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { app.open(score, queue: queue) }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("menu.search.row.\(score.title)")
            .panelListRow()
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        HStack(spacing: 18) {
            Image(systemName: hit.symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                if let subtitle = hit.subtitle {
                    Text(subtitle).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture(perform: hit.action)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("menu.search.hit.\(hit.id)")
        .panelListRow()
    }

    private func matches(_ text: String?) -> Bool { text?.localizedCaseInsensitiveContains(trimmed) ?? false }

    private var results: [SearchHit] {
        var hits: [SearchHit] = []
        if SearchCategory.scores.isIncluded {
            let scores = library.scoresByTitle.filter { matches($0.title) }
            hits += scores.map { score in
                SearchHit(id: "score-\(score.id ?? 0)", symbol: "doc", title: score.title, subtitle: nil) {
                    app.open(score, queue: scores)
                }
            }
        }
        for segment in [ScoresSegment.composers, .genres, .tags, .labels] {
            guard SearchCategory(rawValue: segment.rawValue)?.isIncluded ?? true else { continue }
            let names = Set(library.scores.flatMap(segment.values(of:))).filter(matches)
            hits += names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
                SearchHit(id: "\(segment.rawValue)-\(name)", symbol: segment.symbol, title: name, subtitle: segment.title) {
                    show(segment, name)
                }
            }
        }
        if SearchCategory.setlists.isIncluded {
            hits += library.setlists.filter { !$0.isFolder && matches($0.title) }.map { setlist in
                SearchHit(id: "setlist-\(setlist.id ?? 0)", symbol: "music.note.list", title: setlist.title, subtitle: "Setlists") {
                    showSetlist(setlist)
                }
            }
        }
        if SearchCategory.bookmarks.isIncluded {
            hits += library.bookmarks.filter { matches($0.title) }.compactMap { bookmark in
                guard let score = library.score(id: bookmark.scoreID) else { return nil }
                return SearchHit(id: "bookmark-\(bookmark.id ?? 0)", symbol: "book", title: bookmark.title, subtitle: "Bookmarks \u{00B7} \(score.title)") {
                    tabs.open(score, queue: library.scoresByTitle, startPage: bookmark.startPage)
                    shell.dismissMenu()
                }
            }
        }
        if SearchCategory.actions.isIncluded {
            hits += SearchAction.allCases.filter { matches($0.title) }.map { action in
                SearchHit(id: "action-\(action.rawValue)", symbol: action.symbol, title: action.title, subtitle: "Actions") {
                    perform(action)
                }
            }
        }
        return hits
    }

    private func show(_ segment: ScoresSegment, _ name: String) {
        shell.scoresMenu.segment = segment
        shell.scoresMenu.path = NavigationPath([CategoryRoute(segment: segment, name: name)])
        shell.present(.scores)
    }

    private func showSetlist(_ setlist: Setlist) {
        guard let id = setlist.id else { return }
        shell.setlistsMenu.path = NavigationPath([SetlistRoute(id: id)])
        shell.present(.setlists)
    }

    private func perform(_ action: SearchAction) {
        switch action {
        case .displayOptions:
            shell.dismissMenu()
            shell.showsDisplayOptions = true
        case .import:
            shell.dismissMenu()
            shell.showingImporter = true
        case .settings: shell.present(.settings(.root))
        case .services: shell.present(.services)
        case .backups: shell.present(.backups)
        case .annotate: shell.request(.annotate)
        case .metronome: shell.request(.metronome)
        }
    }
}

private enum SearchAction: String, CaseIterable, Identifiable {
    case displayOptions, `import`, settings, services, backups, annotate, metronome

    var id: String { rawValue }

    var title: String {
        switch self {
        case .displayOptions: "Display Options"
        case .import: "Import"
        case .settings: "Settings"
        case .services: "Services"
        case .backups: "Backups"
        case .annotate: "Annotate"
        case .metronome: "Metronome"
        }
    }

    var symbol: String {
        switch self {
        case .displayOptions: "circle.grid.3x3"
        case .import: "tray.and.arrow.down"
        case .settings: "switch.2"
        case .services: "cloud"
        case .backups: "clock"
        case .annotate: "scribble"
        case .metronome: "metronome"
        }
    }
}
