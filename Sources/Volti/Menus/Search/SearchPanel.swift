import SwiftUI

struct SearchPanel: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var documentQuery: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var shell = shell
        VStack(spacing: 0) {
            header
            if let documentQuery, let model = tabs.active {
                DocumentSearchResults(model: model, query: documentQuery)
            } else {
                FindField(text: $shell.searchQuery, prompt: "Search", identifier: "menu.search.field", focus: $isFocused, capitalization: .sentences)
                    .padding(.horizontal, 20)
                    .padding(.top, -6)
                    .padding(.bottom, -4)
                SearchResultsList(query: shell.searchQuery) { documentQuery = shell.searchQuery }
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
                SearchFiltersButton()
                CircleIconButton(symbol: "xmark", label: "Close") { shell.dismissMenu() }
                    .accessibilityIdentifier("menu.search.close")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .offset(y: -8)
    }
}

private struct SearchFiltersButton: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        CircleIconButton(symbol: "line.3.horizontal.decrease", label: "Filters") { shell.present(.filters, keepingMenu: true) }
            .accessibilityIdentifier("menu.search.settings")
    }
}

private struct SearchHit: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let subtitle: String?
    var snippet: String? = nil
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
    private static let trailingInset: CGFloat = 64

    @State private var annotations: [AnnotationMatch] = []
    @AppStorage(SearchCategory.orderKey) private var order = ""
    private var filter: ScoreFilter { shell.panels.scoreFilter }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var allScores: [Score] { library.scoresByTitle.filter(filter.matches) }

    private var recent: [SearchHit] {
        let limit = max(0, settings.showRecentItems)
        guard limit > 0 else { return [] }
        var hits: [(Date, SearchHit)] = []
        if SearchCategory.scores.isIncluded {
            let scores = library.scores.filter { $0.lastOpenedAt != nil && $0.id != tabs.active?.score.id && filter.matches($0) }
                .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
                .prefix(limit)
            let queue = FlipScope.browsingQueue(Array(scores))
            for score in scores {
                let hit = SearchHit(id: "recent-score-\(score.id ?? 0)", symbol: "doc", title: score.title, subtitle: nil) {
                    app.open(score, queue: queue)
                }
                hits.append((score.lastOpenedAt ?? .distantPast, hit))
            }
        }
        if SearchCategory.bookmarks.isIncluded {
            for (bookmark, date) in RecentBookmarks.dates(for: library.bookmarks) {
                if let hit = bookmarkHit(bookmark) { hits.append((date, hit)) }
            }
        }
        return hits.sorted { $0.0 > $1.0 }.prefix(limit).map { $0.1 }
    }

    var body: some View {
        List {
            if trimmed.isEmpty {
                let recentHits = recent
                if !recentHits.isEmpty {
                    section("Recently Played") {
                        ForEach(recentHits) { hitRow($0) }
                    }
                }
                if SearchCategory.scores.isIncluded {
                    let scores = allScores
                    section("All Scores") {
                        ForEach(scores) { plainRow($0, queue: scores) }
                    }
                }
                if SearchCategory.bookmarks.isIncluded {
                    let bookmarks = bookmarkHits
                    if !bookmarks.isEmpty {
                        section("Bookmarks") { ForEach(bookmarks) { hitRow($0) } }
                    }
                }
            } else {
                if tabs.active != nil {
                    section("This Document") {
                        hitRow(SearchHit(
                            id: "document", symbol: "doc.text.magnifyingglass",
                            title: "Find '\(trimmed)' in the current document\u{2026}", subtitle: nil,
                            action: onFindInDocument))
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("menu.search.findInDocument")
                    }
                }
                let hits = results
                section("Search Results") {
                    ForEach(hits) { hitRow($0) }
                }
            }
        }
        .darkPanelList()
        .contentMargins(.leading, Self.contentInset, for: .scrollContent)
        .contentMargins(.trailing, Self.trailingInset, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .task(id: trimmed) {
            annotations = []
            let term = trimmed
            guard !term.isEmpty, SearchCategory.annotations.isIncluded else { return }
            do {
                try await Task.sleep(for: .milliseconds(160))
                let found = try await AnnotationMatch.find(term, in: app.store.dbQueue)
                try Task.checkCancellation()
                annotations = found
            } catch {
                if !Task.isCancelled { app.errorMessage = error.localizedDescription }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            PanelSectionHeader(title: title, size: 17)
                .padding(.top, -12)
                .padding(.bottom, 4)
                .panelSectionHeader(leading: Self.contentInset, background: Theme.panel.sidebar)
        }
        .listSectionSeparator(.hidden)
    }

    private func plainRow(_ score: Score, queue: [Score]) -> some View {
        Text(score.title)
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
            .rowAction { app.open(score, queue: FlipScope.browsingQueue(queue)) }
            .accessibilityIdentifier("menu.search.row.\(score.title)")
            .panelListRow()
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        HStack(spacing: 14) {
            Image(systemName: hit.symbol)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                if let snippet = hit.snippet {
                    highlightedSearchText(snippet, query: trimmed).font(.system(size: 15)).lineLimit(3)
                }
                if let subtitle = hit.subtitle {
                    Text(subtitle).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .frame(minHeight: hit.subtitle == nil ? 52 : 68)
        .contentShape(Rectangle())
        .rowAction(hit.action)
        .accessibilityIdentifier("menu.search.hit.\(hit.id)")
        .panelListRow()
    }

    private func matches(_ text: String?) -> Bool { text?.localizedCaseInsensitiveContains(trimmed) ?? false }

    private var results: [SearchHit] {
        SearchCategory.ordered(order).filter(\.isIncluded).flatMap(hits)
    }

    private var bookmarkHits: [SearchHit] {
        library.bookmarks.compactMap(bookmarkHit)
    }

    private func bookmarkHit(_ bookmark: PageBookmark) -> SearchHit? {
        guard trimmed.isEmpty || matches(bookmark.title),
              let score = library.score(id: bookmark.scoreID), filter.matches(score) else { return nil }
        return SearchHit(id: "bookmark-\(bookmark.id ?? 0)", symbol: "book", title: bookmark.title,
                         subtitle: "Bookmarks · \(score.title)") {
            RecentBookmarks.record(bookmark)
            app.open(score, startPage: bookmark.startPage)
        }
    }

    private func hits(for category: SearchCategory) -> [SearchHit] {
        switch category {
        case .actions:
            return SearchAction.allCases.filter { matches($0.title) && ($0 != .share || tabs.active != nil) }.map { action in
                SearchHit(id: "action-\(action.rawValue)", symbol: action.symbol, title: action.title, subtitle: "Actions") {
                    perform(action)
                }
            }
        case .scores:
            let scores = allScores.filter { score in
                [score.title, score.composer, score.genres, score.tags, score.labels, score.reference, score.musicalKey]
                    .contains(where: matches)
            }
            return scores.map { score in
                SearchHit(id: "score-\(score.id ?? 0)", symbol: "doc", title: score.title, subtitle: nil) {
                    app.open(score, queue: FlipScope.browsingQueue(scores))
                }
            }
        case .annotations:
            return annotations.compactMap { match in
                guard let score = library.score(id: match.scoreID), filter.matches(score) else { return nil }
                return SearchHit(id: "annotation-\(match.id)", symbol: category.symbol, title: score.title,
                                 subtitle: "Page \(match.page + 1)", snippet: match.snippet) {
                    app.open(score, startPage: match.page)
                }
            }
        case .bookmarks: return bookmarkHits
        case .setlists:
            return library.setlists.filter { !$0.isFolder && matches($0.title) }.map { setlist in
                SearchHit(id: "setlist-\(setlist.id ?? 0)", symbol: "music.note.list", title: setlist.title, subtitle: "Setlists") {
                    showSetlist(setlist)
                }
            }
        case .composers, .genres, .tags, .labels:
            guard let segment = ScoresSegment(rawValue: category.rawValue) else { return [] }
            let names = Set(allScores.flatMap(segment.values(of:))).filter(matches)
            return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
                SearchHit(id: "\(segment.rawValue)-\(name)", symbol: segment.symbol, title: name, subtitle: segment.title) {
                    show(segment, name)
                }
            }
        }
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
        case .share: if let score = tabs.active?.score { shell.present(.share(score)) }
        case .settings: shell.present(.settings(.root))
        case .services: shell.present(.services)
        case .backups: shell.present(.backups)
        case .annotate: shell.request(.annotate)
        case .metronome: shell.request(.metronome)
        }
    }
}

private enum SearchAction: String, CaseIterable, Identifiable {
    case displayOptions, `import`, settings, services, backups, annotate, metronome, share

    var id: String { rawValue }

    var title: String {
        switch self {
        case .displayOptions: "Display Options"
        case .import: "Import"
        case .share: "Share"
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
        case .share: "square.and.arrow.up"
        case .settings: "switch.2"
        case .services: "cloud"
        case .backups: "clock"
        case .annotate: "scribble"
        case .metronome: "metronome"
        }
    }
}
