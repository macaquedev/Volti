import SwiftUI

struct SearchPanel: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var query = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            FindField(text: $query, prompt: "Search", identifier: "menu.search.field",
                      focus: $isFocused, capitalization: .sentences, glass: true)
                .padding(.horizontal, 20)
                .padding(.top, -6)
                .padding(.bottom, 3)
            SearchResultsList(trimmed: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        .background(Theme.panel.sidebar.ignoresSafeArea())
        .panelSurface()
        .onAppear { isFocused = true }
        .onChange(of: shell.panels.isPresented) { _, shown in
            if shown { isFocused = false }
        }
    }

    private var header: some View {
        ZStack {
            Text("Search")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
            HStack(spacing: 12) {
                Spacer()
                GlassCircleButton(symbol: "line.3.horizontal.decrease", label: "Filters", identifier: "menu.search.settings", size: 44) {
                    shell.present(.filters, keepingMenu: true)
                }
                GlassCircleButton(symbol: "xmark", label: "Close", identifier: "menu.search.close", size: 44) {
                    shell.dismissMenu()
                    if !tabs.isEmpty { withAnimation(Motion.chrome) { shell.controlsVisible = false } }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .offset(y: -8)
    }
}

private struct SearchHit: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let subtitle: String?
    var pageMatch: AnnotationMatch?
    var score: Score? = nil
    let action: () -> Void
}

/// Search includes Page and Item bookmarks even when the Scores menu hides
/// them. Cache this ordering only while the search panel is in use.
@MainActor
private final class SearchTitleOrder {
    private var source: [Score] = []
    private var sorted: [Score] = []
    private var ignoreArticles = true
    private var locale = Locale.current

    func ordered(_ scores: [Score], ignoreArticles: Bool) -> [Score] {
        if source != scores || self.ignoreArticles != ignoreArticles || locale != .current {
            source = scores
            self.ignoreArticles = ignoreArticles
            locale = .current
            sorted = SortKey.ordered(scores, ignoreArticles: ignoreArticles)
        }
        return sorted
    }
}

private struct SearchResultsList: View {
    let trimmed: String
    @State private var searchDocument = false
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    private static let contentInset: CGFloat = 85
    private static let trailingInset: CGFloat = 64

    @State private var titleOrder = SearchTitleOrder()
    @State private var categoryNames = SearchCategoryNames()
    @State private var annotations: [AnnotationMatch] = []
    @AppStorage(SearchCategory.orderKey) private var order = ""
    private var filter: ScoreFilter { library.scoreFilter(shell.panels.scoreFilter) }

    private var searchRows: SearchRows {
        let entries = library.visibleEntries
        let expanded: [Score]? = entries.count == library.scores.count ? nil
            : titleOrder.ordered(entries, ignoreArticles: library.ignoreArticles)
        let active = filter
        return SearchRows(listed: library.scoresByTitle, expanded: expanded,
                          includeCategories: !trimmed.isEmpty, isFiltering: active.isActive) {
            includes($0, matching: active)
        }
    }

    private func includes(_ score: Score, matching filter: ScoreFilter) -> Bool {
        if score.isBookmark && !score.isItemBookmark {
            guard let parent = library.document(for: score) else { return false }
            return filter.matches(parent)
        }
        return filter.matches(score)
    }

    private func open(_ score: Score, in scores: [Score]) {
        // An Item-only library can retain a parent for reading without listing it.
        guard let live = tabs.currentEntry(score),
              library.visibleEntries.contains(where: { $0.id == live.id }),
              includes(live, matching: filter) else { return }
        if let id = live.bookmarkID {
            // A retained result can outlive a range edit without either ID changing.
            guard live.bookmarkStart == score.bookmarkStart, live.bookmarkEnd == score.bookmarkEnd,
                  let bookmark = library.bookmarks(for: score.documentID).first(where: { $0.id == id }),
                  library.entry(for: bookmark)?.id == score.id else { return }
            RecentBookmarks.record(bookmark)
        }
        app.open(live, queue: FlipScope.browsingQueue(scores), startPage: live.readerStartPage)
    }

    // Only index the filtered rows. A hidden parent can be loaded to render an Item.
    private func textIndex(_ available: [Score]) -> [Int64: Int] {
        var index: [Int64: Int] = [:]
        for (position, score) in available.enumerated() where !score.isBookmark {
            if let id = score.id, index[id] == nil { index[id] = position }
        }
        return index
    }

    private func textTarget(_ score: Score?, page: Int, noteRevision: String?) -> Score? {
        guard let score, !score.isBookmark, score.documentRange.contains(page),
              noteRevision == nil || noteRevision == score.sha256 else { return nil }
        return score
    }

    private func openTextHit(_ score: Score, page: Int, noteRevision: String?) {
        // The library, filter or PDF revision may have changed since rendering.
        let live = library.visibleEntries.first { $0.id == score.id }
        guard let target = textTarget(live, page: page, noteRevision: noteRevision),
              target.sha256 == score.sha256, target.addedAt == score.addedAt,
              includes(target, matching: filter) else { return }
        if let current = tabs.active, current.score.id == target.id {
            guard current.renderer != nil, current.documentHash == target.sha256,
                  current.score.sha256 == target.sha256, current.score.addedAt == target.addedAt else { return }
            current.show(physicalPage: page)
            shell.dismissForReading()
            withAnimation(Motion.chrome) { shell.controlsVisible = false }
        } else {
            app.open(target, startPage: page)
        }
        if noteRevision != nil, !ShortcutAction.notes.isAvailable {
            app.showSearchNoteIfNeeded(for: target, page: page)
        }
    }

    private func label(for score: Score) -> Score {
        guard score.isBookmark, let parent = library.document(for: score) else { return score }
        var label = score
        label.title += " (\(parent.title))"
        return label
    }

    private var recent: [SearchHit] {
        let limit = max(0, settings.showRecentItems)
        guard limit > 0 else { return [] }
        var hits: [(Date, SearchHit)] = []
        let active = filter
        let scores = library.scores.filter(active.matches)
            .recentlyPlayed(excluding: tabs.active?.score.id, limit: limit)
        for score in scores {
            hits.append((score.lastOpenedAt ?? .distantPast, scoreHit(score, in: scores)))
        }
        let shown = Set(scores.compactMap(\.bookmarkID))
        for (bookmark, date) in RecentBookmarks.dates(for: library.bookmarks) {
            guard let id = bookmark.id, !shown.contains(id), let entry = library.entry(for: bookmark),
                  entry.id != tabs.active?.score.id, includes(entry, matching: active) else { continue }
            hits.append((date, scoreHit(entry, in: [])))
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
                let scores = searchRows.scores
                section("All Scores") {
                    ForEach(scores) { score in
                        scoreRow(score, icon: nil, id: "menu.search.row.\(score.title)") {
                            open(score, in: scores)
                        }
                    }
                }
            } else {
                if let active = tabs.active {
                    section("This Document") {
                        if searchDocument {
                            // Editing an Item's range can change every relative page in the same tab.
                            let source = app.store.pdfSource(for: active.score)
                            DocumentSearchResults(model: active, query: trimmed, source: source)
                                .id(source)
                        } else {
                            hitRow(SearchHit(
                                id: "document", symbol: "doc.text.magnifyingglass",
                                title: "Find '\(trimmed)' in the current document\u{2026}", subtitle: nil,
                                action: { searchDocument = true }))
                                .listRowSeparator(.hidden)
                                .accessibilityIdentifier("menu.search.findInDocument")
                        }
                    }
                }
                let hits = results
                section("Search Results", followsDocument: tabs.active != nil) {
                    ForEach(hits) { hitRow($0) }
                }
            }
        }
        .darkPanelList()
        .contentMargins(.leading, Self.contentInset, for: .scrollContent)
        .contentMargins(.trailing, Self.trailingInset, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: trimmed) { _, _ in searchDocument = false }
        .task(id: trimmed) {
            annotations = []
            let term = trimmed
            guard !term.isEmpty, SearchCategory.text.isIncluded else { return }
            do {
                try await Task.sleep(for: .milliseconds(160))
                // The legacy Notes toggle hides the tool, but saved text remains searchable.
                let found = try await AnnotationMatch.find(term, in: app.store.dbQueue, includeNotes: true)
                try Task.checkCancellation()
                annotations = found
            } catch {
                if !Task.isCancelled { app.errorMessage = error.localizedDescription }
            }
        }
    }

    private func section<Content: View>(_ title: String, followsDocument: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        Section {
            content()
        } header: {
            PanelSectionHeader(title: title, size: 17)
                .padding(.top, followsDocument ? -18 : -12)
                .padding(.bottom, 4)
                .panelSectionHeader(leading: Self.contentInset, background: Theme.panel.sidebar)
        }
        .listSectionSeparator(.hidden)
    }

    private func scoreRow(_ score: Score, icon: String?, id: String, open: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            if let icon { resultIcon(icon) }
            ScoreRowLabel(score: label(for: score), inSearch: true)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .rowAction(open)
        .accessibilityIdentifier(id)
        .panelListRow()
        .scoreSwipeActions(for: score, in: app)
        .scoreContextMenu(for: score, in: app) {
            ScoreOpenButtons(score: score)
            Divider()
            ScoreShareButton(score: score)
            Divider()
            Button("Add To Setlist…", systemImage: "text.badge.plus") { app.addToSetlist([score]) }
            Divider()
            PanelDeleteMenu { Task { await app.delete(score) } }
                .disabled(Restrictions.preventsDeleting)
        }
    }

    private func resultIcon(_ symbol: String) -> some View {
        Group {
            if let icon = Image.customMetadataSymbol(symbol) {
                icon.resizable().scaledToFit()
            } else {
                Image(systemName: symbol)
            }
        }
            .font(.system(size: 24, weight: .light))
            .foregroundStyle(Theme.panel.accent)
            .frame(width: 26)
    }

    private func isCurrent(_ match: AnnotationMatch) -> Bool {
        guard let active = tabs.active, active.physicalPage == match.page else { return false }
        // A note can be current in a bounded Item but still opens its parent.
        if let revision = match.noteRevision {
            return active.score.documentID == match.scoreID && active.score.sha256 == revision
        }
        return active.score.id == match.scoreID
    }

    @ViewBuilder
    private func hitRow(_ hit: SearchHit) -> some View {
        let id = "menu.search.hit.\(hit.id)"
        if let score = hit.score {
            scoreRow(score, icon: trimmed.isEmpty ? nil : hit.symbol, id: id, open: hit.action)
        } else if let match = hit.pageMatch {
            SearchPageRow(title: "\(hit.title), Page \(match.page + 1)", snippet: match.snippet,
                          query: trimmed, current: isCurrent(match), action: hit.action)
                .panelListRow()
                .accessibilityIdentifier(id)
        } else {
            HStack(spacing: 14) {
                resultIcon(hit.symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    if let subtitle = hit.subtitle {
                        Text(subtitle).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                    }
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
            }
            .frame(minHeight: hit.subtitle == nil ? 52 : 68.5)
            .contentShape(Rectangle())
            .rowAction(hit.action)
            .accessibilityIdentifier(id)
            .panelListRow()
        }
    }

    private func matches(_ text: String?) -> Bool { text?.localizedCaseInsensitiveContains(trimmed) ?? false }

    private var results: [SearchHit] {
        let rows = searchRows
        if let categories = rows.categories {
            categoryNames.prepare(for: categories, ignoreArticles: library.ignoreCategoryArticles)
        }
        let hits = SearchCategory.ordered(order).filter(\.isIncluded).flatMap { self.hits(for: $0, in: rows.scores) }
        return SearchCategory.ranked(hits, matching: trimmed, title: \.title)
    }

    private func scoreHit(_ score: Score, in scores: [Score]) -> SearchHit {
        SearchHit(id: "score-\(score.id ?? 0)", symbol: score.isBookmark ? "book" : "doc",
                  title: score.title, subtitle: nil, score: score) {
            open(score, in: scores)
        }
    }

    private func hits(for category: SearchCategory, in available: [Score]) -> [SearchHit] {
        switch category {
        case .actions:
            return Tool.search(trimmed, hasScore: tabs.active != nil).map { tool in
                SearchHit(id: "action-\(tool.id)", symbol: tool.symbol, title: tool.title, subtitle: category.title) {
                    runTool(tool, in: app)
                }
            }
        case .items:
            let scores = available.filter { score in
                if score.isBookmark && !score.isItemBookmark { return matches(score.title) }
                return [score.title, score.composer, score.genres, score.tags, score.labels, score.reference, score.musicalKey]
                    .contains(where: matches)
            }
            return scores.map { scoreHit($0, in: scores) }
        case .text:
            guard !annotations.isEmpty else { return [] }
            let visible = textIndex(available)
            return annotations.compactMap { match in
                guard let position = visible[match.scoreID],
                      let score = textTarget(available[position], page: match.page,
                                             noteRevision: match.noteRevision) else { return nil }
                return SearchHit(id: match.identifier, symbol: "", title: score.title,
                                 subtitle: nil, pageMatch: match) {
                    openTextHit(score, page: match.page, noteRevision: match.noteRevision)
                }
            }
        case .setlists:
            return library.flatSetlists(for: shell.setlistsMenu.sort, matching: trimmed).map { setlist in
                SearchHit(id: "setlist-\(setlist.id ?? 0)", symbol: "music.note.list", title: setlist.title, subtitle: "Setlists") {
                    showSetlist(setlist)
                }
            }
        case .composers, .genres, .tags, .labels:
            guard let segment = ScoresSegment(rawValue: category.rawValue) else { return [] }
            guard let filterCategory = segment.category else { return [] }
            let descriptor = filterCategory.descriptor
            return categoryNames.names(for: filterCategory).filter { matches($0) }.map { name in
                SearchHit(id: "\(segment.rawValue)-\(name)", symbol: descriptor.symbol, title: name, subtitle: descriptor.title) {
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
        shell.setlistsMenu.show(id, in: library.setlists)
        shell.present(.setlists)
    }
}
