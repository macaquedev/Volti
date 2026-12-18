import SwiftUI

struct BookmarksMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(\.menuPresentation) private var presentation
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @State private var query = ""
    @State private var findRevealed = false
    @AppStorage("bookmarks.allFlags") private var allFlags = false
    @AppStorage("setting.itemMetadata") private var itemMetadata = RowMetadata.items
    @State private var pendingFlagDeletion: ScoreStore.FlagDeletion?
    @State private var isEditing = false
    @State private var selection = ScoreSelection()
    @State private var toc: (document: AnnotationDocument, entries: [TocEntry])?
    @State private var importingIndexes = false
    @State private var pendingOutline: AnnotationDocument?
    @State private var filtering = false

    private var tocDocument: AnnotationDocument? {
        guard let score = document, let id = score.id else { return nil }
        return AnnotationDocument(scoreID: id, sha256: score.sha256, addedAt: score.addedAt)
    }

    private struct BookmarkTarget: Equatable {
        let document: AnnotationDocument
        let activeID: Int64?
    }

    private var bookmarkTarget: BookmarkTarget? {
        tocDocument.map { BookmarkTarget(document: $0, activeID: library.membership.activeID) }
    }

    // A docked sidebar can outlive the active score.
    private var tocEntries: [TocEntry] {
        guard let toc, toc.document == tocDocument else { return [] }
        return toc.entries
    }

    private var state: BookmarksMenuState { shell.bookmarksMenu }
    private var model: ReaderModel? { tabs.active }

    // Bookmark coordinates, flags and the table of contents belong to the
    // physical score even when the active tab displays only a range of it.
    private var document: Score? { model.flatMap { library.document(for: $0.score) } }

    private var bookmarks: [PageBookmark] {
        state.visible(library.bookmarks(for: document?.id), query: query,
                      ignoreArticles: library.ignoreArticles, filter: library.scoreFilter(state.filter),
                      entry: library.entry(for:))
    }

    private var flags: [PageFlag] {
        let source = allFlags ? library.flags : library.flags(for: document?.id)
        let filtered = source.filter { flag in
            guard let score = library.score(id: flag.scoreID) else { return false }
            return query.isEmpty || "Page \(flag.page + 1)".localizedCaseInsensitiveContains(query)
                || (allFlags && score.title.localizedCaseInsensitiveContains(query))
        }
        return SortKey.ordered(filtered, ignoreArticles: library.ignoreArticles, by: {
            library.score(id: $0.scoreID)?.title ?? ""
        }) { lhs, rhs in
            return lhs.scoreID == rhs.scoreID ? lhs.page < rhs.page : lhs.scoreID < rhs.scoreID
        }
    }

    private var flagged: Bool { model?.isCurrentPageFlagged == true }
    private var flagTitle: String { flagged ? "Unflag This Page" : "Flag This Page" }
    private var flagSymbol: String { flagged ? "flag.fill" : "flag" }

    private var indexes: [TocEntry] {
        let rows = query.isEmpty ? tocEntries : tocEntries.filter { $0.label.localizedCaseInsensitiveContains(query) }
        switch state.tocSort {
        case .page, .tempo: return rows.sorted { $0.page < $1.page }
        case .title: return SortKey.ordered(rows, ignoreArticles: library.ignoreArticles, by: \.label)
        }
    }

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "bookmarks", isEditing: state.segment == .indexes ? nil : $isEditing) {
                if isEditing { editActions } else { moreActions }
            }
            .overlay(alignment: .leading) {
                if app.isSecondaryWindow && state.segment != .indexes {
                    CircleIconButton(symbol: state.segment == .flags ? flagSymbol : "plus",
                                     label: state.segment == .flags ? flagTitle : "New Bookmark",
                                     iconSize: 22, fill: Theme.panel.floatingControl, action: add)
                        .disabled(model == nil)
                        .padding(.leading, 10)
                }
            }
            .offset(y: app.isSecondaryWindow ? -4 : 0)
            List {
                menuHeader
                    .id(FindAnchor.top)
                    .padding(.trailing, 20)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)

                switch state.segment {
                case .bookmarks: bookmarkRows
                case .flags: flagRows
                case .indexes:
                    if state.layout == .grid, let document {
                        grid(indexes) { entry in
                            BookmarkTile(document: document, page: entry.page, title: entry.label)
                                .rowAction { jump(to: entry.page) }
                                .accessibilityIdentifier("menu.bookmarks.toc.\(entry.page + 1)")
                        }
                    } else {
                        ForEach(indexes) { indexRow($0) }
                    }
                }
            }
            .darkPanelList()
            .revealsFindOnPull($findRevealed)
            .menuFind(.bookmarks, reveal: $findRevealed)
            .contentMargins(.bottom, app.isSecondaryWindow ? 0 : 18, for: .scrollContent)

            // The list can intercept taps at the edges of floating controls.
            // Keep its scrolling surface above the toolbar's hit targets.
            if !app.isSecondaryWindow { bottomBar.padding(.top, 10) }
        }
        .nestedCard(isPresented: $filtering, height: 660, backdrop: Theme.panel.scrim) {
            SetlistFiltersCard(target: .picker($state.filter))
        }
        .onChange(of: state.segment) {
            isEditing = false
            query = ""
            if state.segment == .indexes { findRevealed = true }
        }
        .background {
            // PanelPrompt clears the binding before calling submit.
            let target = pendingOutline
            PanelPrompt(isPresented: Binding(
                get: { pendingOutline != nil }, set: { if !$0 { pendingOutline = nil } }
            ), title: "This will search the current PDF file for a table of contents, and import items that can be used as bookmarks. Would you like to continue?",
                        action: "Import", style: .actionSheet, anchor: .window) { _ in
                if let target { importIndexes(for: target) }
            }
            .allowsHitTesting(false)
        }
        .confirmationDialog("Clear Flags", isPresented: Binding(
            get: { pendingFlagDeletion != nil }, set: { if !$0 { pendingFlagDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingFlagDeletion) { doomed in
            Button("Remove \(doomed.flags.count) Flags", role: .destructive) { deleteFlags(doomed) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: isEditing) { if !isEditing { selection = ScoreSelection() } }
        .onChange(of: document?.id) { isEditing = false; selection = ScoreSelection() }
        .onChange(of: library.membership.activeID) { selection = ScoreSelection() }
        .task(id: tocDocument) {
            guard let score = document, let identity = tocDocument else { toc = nil; return }
            let entries = await TableOfContents.load(source: app.store.documentSource(for: score))
            guard !Task.isCancelled, tocDocument == identity else { return }
            toc = (identity, entries)
        }
    }

    private var showsLetters: Bool {
        state.sort == .title && settings.sectionHeaders != .hidden
    }

    private var sectioned: Bool {
        state.segment == .flags || (state.segment == .bookmarks && showsLetters)
    }

    private var menuHeader: some View {
        @Bindable var state = state
        let secondary = app.isSecondaryWindow
        let subtitle = library.activeLibrary?.title

        return VStack(alignment: .leading, spacing: secondary ? 9 : 0) {
            // SidebarTitle overlays the library name. Reserve its space before Find
            // or the segment bar.
            SidebarTitle(title: SegmentTextLayout.title(state.segment.title), subtitle: subtitle)
                .padding(.bottom, secondary ? 0 : subtitle == nil ? 8 : 24)
            if secondary || findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "menu.bookmarks.find", glass: secondary)
                    .padding(.bottom, secondary ? 0 : 10)
            }
            if !secondary {
                IconSegmentBar(items: BookmarksSegment.items, selection: $state.segment)
                    .padding(.top, 10)
            }
        }
        .padding(.top, secondary ? 4 : subtitle == nil ? 5 : 8.5)
        .padding(.bottom, secondary ? 10 : sectioned ? 2 : 8)
    }

    // MARK: Rows

    @ViewBuilder
    private var bookmarkRows: some View {
        if showsLetters {
            // Localized order can interleave initials (Air, Ändante, Apple).
            // Use the first row of each run so repeated headers have distinct IDs.
            ForEach(bookmarkSections, id: \.rows.first?.id) { section in
                Section {
                    bookmarkItems(section.rows)
                } header: {
                    let prominent = settings.sectionHeaders == .prominent
                    ScoreSectionHeader(title: section.letter, usesDots: false, prominent: prominent)
                        .padding(.vertical, prominent ? 2 : 0)
                        .offset(y: -7)
                        .panelSectionHeader(leading: 20, background: presentation.background)
                }
            }
        } else {
            bookmarkItems(bookmarks)
        }
    }

    private func grid<Row: Identifiable, Cell: View>(_ rows: [Row], @ViewBuilder cell: @escaping (Row) -> Cell) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 20) {
            ForEach(rows, content: cell)
        }
        .padding(.horizontal, 30)
        .padding(.top, sectioned ? 16 : 18)
        .listRowSeparator(.hidden)
        .panelListRow()
    }

    @ViewBuilder
    private func bookmarkItems(_ rows: [PageBookmark]) -> some View {
        if state.layout == .grid, let document {
            let target = bookmarkTarget
            grid(rows) { bookmark in
                BookmarkTile(document: document, page: bookmark.startPage, title: bookmark.title,
                             subtitle: bookmark.isItem ? library.entry(for: bookmark)?.composer : nil,
                             current: bookmark.id != nil && model?.score.bookmarkID == bookmark.id,
                             selected: isEditing ? selection.contains(bookmark.id) : nil,
                             bookmark: bookmark, edit: { edit([bookmark]) })
                    .rowAction { activate(bookmark) }
                    .accessibilityIdentifier("menu.bookmarks.row.\(bookmark.title)")
                    .pageContextMenu(score: document, page: bookmark.startPage, in: app) {
                        if !isEditing { actions(for: [bookmark], target: target) }
                    }
            }
        } else {
            ForEach(rows) { bookmarkRow($0) }
        }
    }

    private func activate(_ bookmark: PageBookmark) {
        if isEditing { selection.toggle(bookmark.id) } else { open(bookmark) }
    }

    private var bookmarkSections: [(letter: String, rows: [PageBookmark])] {
        var sections: [(letter: String, rows: [PageBookmark])] = []
        for bookmark in bookmarks {
            let first = bookmark.title.first.map { String($0).uppercased() } ?? "#"
            let letter = first.first?.isLetter == true ? first : "#"
            if sections.last?.letter == letter { sections[sections.count - 1].rows.append(bookmark) } else { sections.append((letter, [bookmark])) }
        }
        return sections
    }

    private func bookmarkRow(_ bookmark: PageBookmark) -> some View {
        let target = bookmarkTarget
        let isSelected = selection.contains(bookmark.id)
        let entry = library.entry(for: bookmark)
        let details = ScoreRowDetails(bookmark: bookmark, entry: entry, visible: itemMetadata)
        let active = bookmark.id != nil && model?.score.bookmarkID == bookmark.id
        return HStack(spacing: 14) {
            Button { activate(bookmark) } label: {
                HStack(spacing: 14) {
                    if isEditing { SelectionCircle(isSelected: isSelected) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(bookmark.title).font(.system(size: 17))
                            .foregroundStyle(active ? Theme.panel.accent : Theme.panel.primaryText)
                        Text(details.subtitle).font(.system(size: 15))
                            .foregroundStyle(active ? Theme.panel.accent : Theme.panel.secondaryText)
                        ScoreBadgeLine(badges: details.badges)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, details.badges.isEmpty ? 7 : 6)
                .frame(minHeight: details.minimumHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.bookmarks.row.\(bookmark.title)")
            if !isEditing {
                InfoButton(symbol: bookmark.isItem ? "bookmark.circle" : "location.circle", identifier: "menu.bookmarks.edit") { edit([bookmark]) }
            }
        }
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 11)
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 20 }
        .scoreSwipeActions(for: entry, in: app, enabled: !isEditing, addID: "menu.bookmarks.add") {
            deleteBookmarks([bookmark], target: target)
        }
        .pageContextMenu(score: document, page: bookmark.startPage, in: app) {
            if !isEditing { actions(for: [bookmark], target: target) }
        }
    }

    private enum Destination { case current, tab, window }

    private func open(_ bookmark: PageBookmark, in destination: Destination = .current) {
        guard let model, let document, bookmark.scoreID == document.id,
              library.bookmarks(for: document.id).contains(bookmark) else { return }
        let target: Score
        let page: Int
        if bookmark.isItem {
            guard let entry = library.entry(for: bookmark), entry.isItemBookmark else { return }
            target = entry
            page = 0
        } else {
            target = document
            page = bookmark.startPage
        }
        RecentBookmarks.record(bookmark)
        switch destination {
        case .current:
            if model.score.id == target.id { jump(to: bookmark.startPage) }
            else { app.open(target, startPage: page) }
        case .tab:
            if model.score.id == target.id {
                app.open(target, playback: model.queue, inNewTab: true, startPage: page)
            } else {
                app.open(target, inNewTab: true, startPage: page)
            }
        case .window:
            if model.score.id == target.id {
                app.openWindow(model.queue.current, playback: model.queue, startPage: page)
            } else {
                app.openWindow(target, startPage: page)
            }
        }
    }

    @ViewBuilder
    private var flagRows: some View {
        let rows = flags
        if !rows.isEmpty {
            Section {
                if state.layout == .grid {
                    grid(rows) { flag in
                        if let score = library.score(id: flag.scoreID) {
                            let page = "Page \(flag.page + 1)"
                            BookmarkTile(document: score, page: flag.page, title: allFlags ? score.title : page,
                                         subtitle: allFlags ? page : nil,
                                         selected: isEditing ? selection.contains(flag.id) : nil)
                                .rowAction { activate(flag) }
                                .accessibilityIdentifier("menu.bookmarks.flag.\(flag.page + 1)")
                        }
                    }
                } else {
                    ForEach(rows) { flagRow($0) }
                }
            } header: {
                Image(systemName: "flag.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .offset(y: -5)
                    .panelSectionHeader(leading: 20, background: presentation.background)
            }
        }
    }

    private func activate(_ flag: PageFlag) {
        if isEditing { selection.toggle(flag.id) }
        else if flag.scoreID == document?.id { jump(to: flag.page) }
        else if let score = library.score(id: flag.scoreID) { app.open(score, startPage: flag.page) }
    }

    private func flagRow(_ flag: PageFlag) -> some View {
        let isSelected = selection.contains(flag.id)
        return HStack(spacing: 14) {
            if isEditing { SelectionCircle(isSelected: isSelected) }
            VStack(alignment: .leading, spacing: 2) {
                if allFlags, let score = library.score(id: flag.scoreID) {
                    Text(score.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                }
                Text("Page \(flag.page + 1)")
                    .font(.system(size: allFlags ? 13 : 17))
                    .foregroundStyle(allFlags ? Theme.panel.secondaryText : Theme.panel.primaryText)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer()
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .rowAction { activate(flag) }
        .accessibilityIdentifier("menu.bookmarks.flag.\(flag.page + 1)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 20 }
        .swipeActions(edge: .trailing) {
            let request = flagDeletion([flag])
            Button { deleteFlags(request) } label: {
                PanelActionLabel("Unflag Page", systemImage: "flag.slash")
            }
            .tint(Theme.panel.removeAction)
        }
    }

    private func indexRow(_ entry: TocEntry) -> some View {
        HStack {
            Text(entry.label)
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                .padding(.leading, CGFloat(entry.depth) * 16)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer()
            Text("\(entry.page + 1)").foregroundStyle(Theme.panel.secondaryText).monospacedDigit()
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .rowAction { jump(to: entry.page) }
        .accessibilityIdentifier("menu.bookmarks.toc.\(entry.page + 1)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
    }

    // MARK: Menus

    @ViewBuilder
    private var moreActions: some View {
        @Bindable var state = state
        if state.segment == .flags {
            MenuChoice(title: "Current Score", symbol: "flag", value: false, selection: $allFlags)
            MenuChoice(title: "All Scores", symbol: "flag.2.crossed", value: true, selection: $allFlags)
        } else {
            Section("Sorting") {
                ForEach(BookmarkSort.allCases) { sort in
                    if state.segment == .bookmarks || sort != .tempo {
                        MenuChoice(title: sort.title, symbol: sort.symbol, value: sort,
                                   selection: state.segment == .indexes ? $state.tocSort : $state.sort)
                    }
                }
            }
            if state.segment == .bookmarks {
                FiltersMenuSection(isActive: state.filter.isActive, identifier: "menu.bookmarks.filters") {
                    filtering = true
                } reset: {
                    state.filter = SetlistContentFilter()
                }
            }
        }
        LayoutMenuSection(selection: $state.layout)
    }

    @ViewBuilder
    private var editActions: some View {
        Section {
            Button("Select All", systemImage: "checkmark.circle") {
                if state.segment == .flags { selection.selectAll(flags) }
                else { selection.selectAll(bookmarks) }
            }
            Button("Select None", systemImage: "circle") { selection = ScoreSelection() }
        }
        if state.segment == .flags {
            Section {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    if let chosen = selection.completeSelection(in: flags) { deleteFlags(flagDeletion(chosen)) }
                }
                .disabled(selection.isEmpty)
            }
        } else if state.segment == .bookmarks {
            bookmarkActions
        }
    }

    @ViewBuilder
    private var bookmarkActions: some View {
        if let chosen = selection.completeSelection(in: bookmarks) {
            actions(for: chosen, target: bookmarkTarget)
        }
    }

    @ViewBuilder
    private func actions(for chosen: [PageBookmark], target: BookmarkTarget?) -> some View {
        let entries = chosen.compactMap { library.entry(for: $0) }
        let available = !chosen.isEmpty && entries.count == chosen.count
        if chosen.count <= 1 {
            Section {
                if !app.isSecondaryWindow {
                    Button("New Tab", systemImage: "plus.square.on.square") {
                        if let first = chosen.first, selectionIsCurrent(chosen) { open(first, in: .tab) }
                    }
                    .disabled(chosen.isEmpty)
                }
                if supportsMultipleWindows {
                    Button("New Window", systemImage: "macwindow.badge.plus") {
                        if let first = chosen.first, selectionIsCurrent(chosen) { open(first, in: .window) }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
        Section {
            if available, entries.count == 1, let entry = entries.first {
                ScoreShareButton(score: entry)
            } else {
                OriginalPDFShareLink(scores: available ? entries : [], store: app.store)
            }
            if chosen.isEmpty || state.canEdit(chosen) {
                Button("Edit", systemImage: "info.circle") { edit(chosen) }
                    .disabled(chosen.isEmpty)
            }
            Button("Copy", systemImage: "doc.on.doc") { ScoreClipboard.copy(entries, in: app) }
                .disabled(!available)
            Button("Clone", systemImage: "plus.square.on.square") {
                guard let target, target == bookmarkTarget, selectionIsCurrent(chosen) else { return }
                let collections = app.collections
                Task {
                    do { try await collections.cloneBookmarks(chosen, for: target.document, activeID: target.activeID) }
                    catch { app.errorMessage = error.localizedDescription }
                }
            }
            .disabled(chosen.isEmpty || target == nil)
        }
        Section {
            if let recent = app.recentSetlist {
                Button("Add To \u{201C}\(recent.title)\u{201D}", systemImage: "text.badge.checkmark") {
                    app.addToSetlist(entries, to: recent)
                }
                .disabled(!available)
            }
            Button("Add To Setlist…", systemImage: "text.badge.plus") { app.addToSetlist(entries) }
                .disabled(!available)
        }
        Section {
            PanelDeleteMenu { deleteBookmarks(chosen, target: target) }
                .disabled(chosen.isEmpty || Restrictions.preventsDeleting)
        }
    }

    private func add() {
        if state.segment == .flags { flagCurrentPage() } else { newBookmark() }
    }

    private var canImportOutline: Bool {
        !importingIndexes && toc != nil && toc?.document == tocDocument
    }

    private var bottomBar: some View {
        SidebarBottomBar { height in
            if state.segment == .indexes {
                GlassCircleButton(symbol: "square.and.arrow.down", label: "Import",
                                  identifier: "menu.bookmarks.import", size: 44) {
                    pendingOutline = tocDocument
                }
                .disabled(!canImportOutline)
            } else if state.segment == .flags && !isEditing {
                GlassCircleButton(symbol: "flag", label: flagTitle, identifier: "menu.bookmarks.new",
                                  size: 44, selected: flagged, action: flagCurrentPage)
                    .disabled(model == nil)
            } else {
                GlassButtonGroup(height: height) {
                    GlassIcon(symbol: state.segment == .flags ? flagSymbol : "plus",
                              label: state.segment == .flags ? flagTitle : "New Bookmark",
                              identifier: "menu.bookmarks.new", action: add)
                        .disabled(model == nil)
                    if state.segment == .flags {
                        GlassIcon(symbol: "trash", label: "Clear Flags", identifier: "menu.bookmarks.clearFlags") {
                            pendingFlagDeletion = flagDeletion(flags)
                        }
                        .disabled(flags.isEmpty)
                    } else {
                        BookmarkIndexesButton()
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func jump(to page: Int) {
        guard let model, let document else { return }
        guard model.score.documentRange.contains(page) else {
            app.open(document, startPage: page)
            return
        }
        model.show(physicalPage: page)
        shell.dismissForReading()
        shell.hideControlsAfterNavigation()
    }

    private func newBookmark() {
        guard let model, let document else { return }
        shell.present(.bookmark(BookmarkDraft(score: document, pageCount: document.pageCount, page: model.physicalPage)), keepingMenu: true)
    }

    private func selectionIsCurrent(_ chosen: [PageBookmark]) -> Bool {
        !isEditing || selection.completeSelection(in: bookmarks) == chosen
    }

    private func edit(_ chosen: [PageBookmark]) {
        guard selectionIsCurrent(chosen), let document,
              let editor = state.editor(for: chosen, in: document, entry: library.entry(for:)) else { return }
        switch editor {
        case .metadata(let items):
            shell.showMetadata(for: items)
        case .card(let bookmark):
            shell.present(.bookmark(BookmarkDraft(score: document, pageCount: document.pageCount, bookmark: bookmark)), keepingMenu: true)
        }
    }

    private func flagCurrentPage() {
        guard let model, let document else { return }
        let page = model.physicalPage
        Task { await app.toggleFlag(on: document, page: page) }
    }

    private func deleteBookmarks(_ doomed: [PageBookmark], target: BookmarkTarget?) {
        guard !Restrictions.preventsDeleting, !doomed.isEmpty else { return }
        guard let target, target == bookmarkTarget, selectionIsCurrent(doomed) else {
            app.errorMessage = CollectionsStore.BookmarkError.stale.localizedDescription
            return
        }
        let collections = app.collections
        Task {
            do {
                try await collections.deleteBookmarks(doomed, for: target.document, activeID: target.activeID)
                selection.subtract(doomed.compactMap(\.id))
            } catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func flagDeletion(_ flags: [PageFlag]) -> ScoreStore.FlagDeletion {
        .init(flags, activeID: library.membership.activeID, scoresByID: library.scoresByID)
    }

    private func deleteFlags(_ request: ScoreStore.FlagDeletion) {
        let store = app.store
        Task {
            do {
                try await store.deleteFlags(request)
                selection.subtract(request.flags.compactMap(\.id))
            } catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func importIndexes(for target: AnnotationDocument) {
        guard canImportOutline, let toc, toc.document == target else { return }
        shell.bookmarksMenu.segment = .bookmarks
        guard !toc.entries.isEmpty else { return }
        importingIndexes = true
        let collections = app.collections
        Task {
            defer { importingIndexes = false }
            do {
                try await collections.importBookmarks(toc.entries.map { ($0.label, $0.page) }, for: toc.document)
            } catch { app.errorMessage = error.localizedDescription }
        }
    }
}
