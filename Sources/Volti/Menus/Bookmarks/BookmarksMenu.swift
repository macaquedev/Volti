import SwiftUI

struct BookmarksMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    @State private var query = ""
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
        let all = library.flags(for: model?.score.id)
        return query.isEmpty ? all : all.filter { "Page \($0.page + 1)".localizedCaseInsensitiveContains(query) }
    }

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
                    FindField(text: $query, identifier: "menu.bookmarks.find")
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
        }
        .overlay(alignment: .bottom) { bottomBar }
        .onChange(of: state.segment) { isEditing = false }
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
            if isEditing { SelectionCircle(isSelected: isSelected) }
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Text(bookmark.pageDescription).font(.system(size: 13)).foregroundStyle(Theme.panel.secondaryText)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            if !isEditing {
                InfoButton(symbol: "location.circle", identifier: "menu.bookmarks.edit") { edit(bookmark) }
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .rowAction {
            if isEditing { toggle(bookmark.id) } else { jump(to: bookmark.startPage) }
        }
        .accessibilityIdentifier("menu.bookmarks.row.\(bookmark.title)")
        .panelListRow(insetLeading: 20)
        .padding(.trailing, 20)
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleteBookmarks([bookmark]) }
        }
    }

    private func flagRow(_ flag: PageFlag) -> some View {
        let isSelected = flag.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            if isEditing { SelectionCircle(isSelected: isSelected) }
            Image(systemName: "flag.fill").foregroundStyle(Theme.panel.accent).frame(width: 24)
            Text("Page \(flag.page + 1)")
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer()
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .rowAction {
            if isEditing { toggle(flag.id) } else { jump(to: flag.page) }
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
        Section("Sorting") {
            Picker("Sorting", selection: $state.sort) {
                ForEach(BookmarkSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        }
        Section {
            Button("Flag This Page", systemImage: "flag") { flagCurrentPage() }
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

    private var bottomBar: some View {
        SidebarBottomBar {
            GlassButtonGroup {
                GlassIcon(symbol: "plus", label: state.segment == .flags ? "Flag This Page" : "New Bookmark", identifier: "menu.bookmarks.new") {
                    if state.segment == .flags { flagCurrentPage() } else { newBookmark() }
                }
                .disabled(model == nil)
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

    // MARK: Actions

    private func toggle(_ id: Int64?) {
        guard let id else { return }
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    private func jump(to page: Int) {
        model?.jump(page)
        shell.dismissMenu()
    }

    private func newBookmark() {
        guard let model else { return }
        shell.present(.bookmark(BookmarkDraft(score: model.score, pageCount: model.pageCount, page: model.currentPage)), keepingMenu: true)
    }

    private func edit(_ bookmark: PageBookmark) {
        guard let model else { return }
        shell.present(.bookmark(BookmarkDraft(score: model.score, pageCount: model.pageCount, bookmark: bookmark)), keepingMenu: true)
    }

    private func flagCurrentPage() {
        guard let model else { return }
        Task { await app.toggleFlag(on: model.score, page: model.currentPage) }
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
        Task { try? await store.deleteFlags(ids: ids) }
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
