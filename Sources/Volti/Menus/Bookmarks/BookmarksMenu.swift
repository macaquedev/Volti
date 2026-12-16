import SwiftUI

struct BookmarksMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    @State private var query = ""
    @State private var findRevealed = false
    @AppStorage("bookmarks.allFlags") private var allFlags = false
    @State private var pendingFlagDeletion: [PageFlag] = []
    @State private var isEditing = false
    @State private var selection = Set<Int64>()
    @State private var tocEntries: [TocEntry] = []

    private var state: BookmarksMenuState { shell.bookmarksMenu }
    private var model: ReaderModel? { tabs.active }

    private var bookmarks: [PageBookmark] {
        let all = library.bookmarks(for: model?.score.id)
        let filtered = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) }
        switch state.sort {
        case .page: return filtered
        case .title: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private var flags: [PageFlag] {
        let source = allFlags ? library.flags : library.flags(for: model?.score.id)
        return source.filter { flag in
            guard let score = library.score(id: flag.scoreID) else { return false }
            return query.isEmpty || "Page \(flag.page + 1)".localizedCaseInsensitiveContains(query)
                || (allFlags && score.title.localizedCaseInsensitiveContains(query))
        }.sorted { lhs, rhs in
            let left = library.score(id: lhs.scoreID)?.title ?? ""
            let right = library.score(id: rhs.scoreID)?.title ?? ""
            let order = left.localizedStandardCompare(right)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.scoreID == rhs.scoreID ? lhs.page < rhs.page : lhs.scoreID < rhs.scoreID
        }
    }

    private var flagged: Bool { model?.isCurrentPageFlagged == true }
    private var flagTitle: String { flagged ? "Unflag This Page" : "Flag This Page" }
    private var flagSymbol: String { flagged ? "flag.fill" : "flag" }

    private var indexes: [TocEntry] {
        query.isEmpty ? tocEntries : tocEntries.filter { $0.label.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "bookmarks", isEditing: state.segment == .indexes ? nil : $isEditing) {
                if isEditing { editActions } else { moreActions }
            }
            List {
                VStack(alignment: .leading, spacing: 16) {
                    SidebarTitle(title: state.segment.title)
                    if !isEditing && (findRevealed || !query.isEmpty) { FindField(text: $query, identifier: "menu.bookmarks.find") }
                    IconSegmentBar(items: BookmarksSegment.items, selection: $state.segment)
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
                .padding(.trailing, 20)
                .listRowSeparator(.hidden)
                .panelListRow(insetLeading: 20)

                switch state.segment {
                case .bookmarks: bookmarkRows
                case .flags: ForEach(flags) { flagRow($0) }
                case .indexes: ForEach(indexes) { indexRow($0) }
                }
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
            .revealsFindOnPull($findRevealed)
        }
        .overlay(alignment: .bottom) { bottomBar }
        .onChange(of: state.segment) { isEditing = false; query = "" }
        .confirmationDialog("Clear Flags", isPresented: Binding(
            get: { !pendingFlagDeletion.isEmpty }, set: { if !$0 { pendingFlagDeletion = [] } }
        ), titleVisibility: .visible, presenting: pendingFlagDeletion) { doomed in
            Button("Remove \(doomed.count) Flags", role: .destructive) { deleteFlags(doomed) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .task(id: model?.score.id) {
            guard let score = model?.score else { tocEntries = []; return }
            tocEntries = await TableOfContents.load(url: app.store.fileURL(for: score))
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var bookmarkRows: some View {
        if state.sort == .title {
            ForEach(bookmarkSections, id: \.letter) { section in
                Section {
                    ForEach(section.rows) { bookmarkRow($0) }
                } header: {
                    PanelSectionHeader(title: section.letter, size: 16)
                        .padding(.leading, 20)
                        .padding(.top, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel.sidebar)
                        .listRowInsets(EdgeInsets())
                }
            }
        } else {
            ForEach(bookmarks) { bookmarkRow($0) }
        }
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
        let isSelected = bookmark.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            Button {
                if isEditing { toggle(bookmark.id) }
                else {
                    RecentBookmarks.record(bookmark)
                    jump(to: bookmark.startPage)
                }
            } label: {
                HStack(spacing: 14) {
                    if isEditing { SelectionCircle(isSelected: isSelected) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bookmark.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                        Text(bookmark.pageDescription).font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.bookmarks.row.\(bookmark.title)")
            if !isEditing {
                InfoButton(symbol: bookmark.isItem ? "bookmark.circle" : "location.circle", identifier: "menu.bookmarks.edit") { edit(bookmark) }
            }
        }
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleteBookmarks([bookmark]) }
        }
        .pageContextMenu(score: model?.score, page: bookmark.startPage) {
            if !isEditing {
                Button("New Tab", systemImage: "plus.square.on.square") { openInTab(bookmark) }
                Button("Edit", systemImage: "info.circle") { edit(bookmark) }
                Button("Delete", systemImage: "trash", role: .destructive) { deleteBookmarks([bookmark]) }
            }
        }
    }

    private func openInTab(_ bookmark: PageBookmark) {
        guard let model else { return }
        RecentBookmarks.record(bookmark)
        app.open(model.score, queue: model.queue.items, position: model.queue.index,
                 inNewTab: true, startPage: bookmark.startPage)
    }

    private func flagRow(_ flag: PageFlag) -> some View {
        let isSelected = flag.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            if isEditing { SelectionCircle(isSelected: isSelected) }
            Image(systemName: "flag.fill").foregroundStyle(Theme.panel.accent).frame(width: 24)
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
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .rowAction {
            if isEditing { toggle(flag.id) }
            else if flag.scoreID == model?.score.id { jump(to: flag.page) }
            else if let score = library.score(id: flag.scoreID) { app.open(score, startPage: flag.page) }
        }
        .accessibilityIdentifier("menu.bookmarks.flag.\(flag.page + 1)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "flag.slash", role: .destructive) { deleteFlags([flag]) }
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
            Picker("Show Flags", selection: $allFlags) {
                Text("Current Score").tag(false)
                Text("All Scores").tag(true)
            }
            .pickerStyle(.inline)
        } else if state.segment == .bookmarks {
            Section("Sorting") {
                Picker("Sorting", selection: $state.sort) {
                    ForEach(BookmarkSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            }
        }
        Section {
            Button(flagTitle, systemImage: flagSymbol) { flagCurrentPage() }
                .disabled(model == nil)
        }
    }

    @ViewBuilder
    private var editActions: some View {
        Section {
            Button("Select All", systemImage: "checkmark.circle") {
                selection = Set(state.segment == .flags ? flags.compactMap(\.id) : bookmarks.compactMap(\.id))
            }
            Button("Select None", systemImage: "circle") { selection = [] }
        }
        if state.segment == .bookmarks { bookmarkActions }
        Section {
            Button("Delete", systemImage: "trash", role: .destructive) {
                if state.segment == .flags {
                    deleteFlags(flags.filter { $0.id.map(selection.contains) ?? false })
                } else {
                    deleteBookmarks(bookmarks.filter { $0.id.map(selection.contains) ?? false })
                }
            }
            .disabled(selection.isEmpty)
        }
    }

    private var selectedBookmarks: [PageBookmark] {
        bookmarks.filter { $0.id.map(selection.contains) ?? false }
    }

    @ViewBuilder
    private var bookmarkActions: some View {
        let chosen = selectedBookmarks
        let fileURL = model.map { app.store.fileURL(for: $0.score) }
        Section {
            Button("New Tab", systemImage: "plus.square.on.square") {
                if let first = chosen.first { openInTab(first) }
            }
            .disabled(chosen.isEmpty || model == nil)
        }
        Section {
            if let fileURL {
                ShareLink(item: fileURL) { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(chosen.isEmpty)
            }
            Button("Edit", systemImage: "info.circle") { if let first = chosen.first { edit(first) } }
                .disabled(chosen.isEmpty)
            Button("Copy", systemImage: "doc.on.doc") {
                if let fileURL { UIPasteboard.general.urls = [fileURL] }
            }
            .disabled(chosen.isEmpty || fileURL == nil)
            Button("Clone", systemImage: "plus.square.on.square") { cloneBookmarks(chosen) }
                .disabled(chosen.isEmpty)
        }
        Section {
            if let recent = recentSetlist {
                Button("Add To \u{201C}\(recent.title)\u{201D}", systemImage: "text.badge.checkmark") { addScore(to: recent) }
                    .disabled(chosen.isEmpty)
            }
            Menu("Add To Setlist\u{2026}", systemImage: "text.badge.plus") {
                ForEach(library.setlists.filter { !$0.isFolder }) { setlist in
                    Button(setlist.title) { addScore(to: setlist) }
                }
            }
            .disabled(chosen.isEmpty)
        }
    }

    private var recentSetlist: Setlist? {
        let id = Int64(UserDefaults.standard.integer(forKey: TitleMenu.recentSetlistKey))
        return library.setlists.first { $0.id == id && !$0.isFolder }
    }

    private func addScore(to setlist: Setlist) {
        guard let setlistID = setlist.id, let scoreID = model?.score.id else { return }
        let collections = app.collections
        UserDefaults.standard.set(Int(setlistID), forKey: TitleMenu.recentSetlistKey)
        Task { try? await collections.append(scoreIDs: [scoreID], to: setlistID) }
    }

    private func cloneBookmarks(_ source: [PageBookmark]) {
        let collections = app.collections
        Task {
            for bookmark in source {
                try? await collections.addBookmark(scoreID: bookmark.scoreID, title: bookmark.title, startPage: bookmark.startPage, endPage: bookmark.endPage)
            }
        }
    }

    private var bottomBar: some View {
        SidebarBottomBar {
            GlassButtonGroup {
                GlassIcon(symbol: state.segment == .flags ? flagSymbol : "plus", label: state.segment == .flags ? flagTitle : "New Bookmark", identifier: "menu.bookmarks.new") {
                    if state.segment == .flags { flagCurrentPage() } else { newBookmark() }
                }
                .disabled(model == nil)
                if state.segment == .flags {
                    GlassIcon(symbol: "trash", label: "Clear Flags", identifier: "menu.bookmarks.clearFlags") {
                        pendingFlagDeletion = flags
                    }
                    .disabled(flags.isEmpty)
                } else {
                    Menu {
                        Button("Import as Bookmarks", systemImage: "square.and.arrow.down") { importIndexes() }
                            .disabled(tocEntries.isEmpty)
                        Button("Show Indexes", systemImage: "list.bullet.rectangle") { shell.bookmarksMenu.segment = .indexes }
                    } label: {
                        Image(systemName: "tablecells.badge.ellipsis")
                            .font(.system(size: 21))
                            .foregroundStyle(Theme.panel.primaryText)
                            .frame(width: 46, height: 46)
                    }
                    .accessibilityLabel("Indexes")
                    .accessibilityIdentifier("menu.bookmarks.indexes")
                }
            }
        }
    }

    // MARK: Actions

    private func toggle(_ id: Int64?) {
        guard let id else { return }
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func jump(to page: Int) {
        model?.show(physicalPage: page)
        shell.dismissMenu()
        withAnimation(Motion.chrome) { shell.controlsVisible = false }
    }

    private func newBookmark() {
        guard let model else { return }
        shell.present(.bookmark(BookmarkDraft(score: model.score, pageCount: model.physicalPageCount, page: model.physicalPage)), keepingMenu: true)
    }

    private func edit(_ bookmark: PageBookmark) {
        guard let model else { return }
        shell.present(.bookmark(BookmarkDraft(score: model.score, pageCount: model.physicalPageCount, bookmark: bookmark)), keepingMenu: true)
    }

    private func flagCurrentPage() {
        guard let model else { return }
        Task { await app.toggleFlag(on: model.score, page: model.physicalPage) }
    }

    private func deleteBookmarks(_ doomed: [PageBookmark]) {
        let ids = doomed.compactMap(\.id)
        selection.subtract(ids)
        let collections = app.collections
        Task { try? await collections.deleteBookmarks(ids: ids) }
    }

    private func deleteFlags(_ doomed: [PageFlag]) {
        let ids = doomed.compactMap(\.id)
        selection.subtract(ids)
        let store = app.store
        Task {
            do { try await store.deleteFlags(ids: ids) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func importIndexes() {
        guard let scoreID = model?.score.id else { return }
        let collections = app.collections
        let batch = tocEntries
        Task {
            for entry in batch {
                try? await collections.addBookmark(scoreID: scoreID, title: entry.label, startPage: entry.page, endPage: nil)
            }
        }
        shell.bookmarksMenu.segment = .bookmarks
    }
}
