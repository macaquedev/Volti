import SwiftUI

struct ScoreListView: View {
    let title: String
    let scores: [Score]
    var recentOnly = false
    var showsSegments = false
    var onBack: (() -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @State private var isEditing = false
    @State private var selection = ScoreSelection()
    @State private var mergeTitle = ""
    @State private var pendingMerge: [Score] = []
    @State private var query = ""
    @State private var findRevealed = false
    @State private var derived = ScoreListDerived()
    @State private var pendingDelete: [Score] = []
    @State private var collapsedRecents = Set<String>()

    private var state: ScoresMenuState { shell.scoresMenu }
    private var filter: ScoreFilter { shell.panels.scoreFilter }
    private var showsGrid: Bool { state.layout == .grid }
    private var flipQueue: [Score] { FlipScope.browsingQueue(derived.visible) }
    private var selectedScores: [Score] { selection.selected(in: derived.visible) }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "scores", onBack: onBack, isEditing: $isEditing, moreIsHighlighted: filter.isActive) {
                if isEditing { editActions } else { viewActions }
            }
            if showsGrid { grid } else { list }
        }
        .overlay(alignment: .bottom) { bottomBar }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: recompute)
        .onChange(of: scores) { recompute() }
        .onChange(of: query) { recompute() }
        .onChange(of: state.sort) { recompute() }
        .onChange(of: recentOnly) { recompute() }
        .onChange(of: filter) { recompute() }
        .onChange(of: settings.showSectionHeaders) { recompute() }
        .onChange(of: isEditing) { if !isEditing { selection = ScoreSelection() } }
        .alert("Merge Scores", isPresented: Binding(
            get: { !pendingMerge.isEmpty }, set: { if !$0 { pendingMerge = [] } }
        ), presenting: pendingMerge) { selected in
            TextField("Title", text: $mergeTitle).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Merge") {
                let title = mergeTitle
                Task {
                    if await app.merge(selected, title: title) != nil { isEditing = false }
                }
            }.disabled(mergeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete \(pendingDelete[0].title)?" : "Delete \(pendingDelete.count) items?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                let doomed = pendingDelete
                pendingDelete = []
                selection = ScoreSelection()
                Task { await app.moveToTrash(doomed) }
            }
        } message: {
            Text("Deleted items stay in Recently Deleted (Tools ▸ Backup) for 7 days.")
        }
    }

    private func recompute() {
        derived = .make(
            scores: scores, sort: state.sort, recentOnly: recentOnly, query: query, filter: filter,
            groupsByLetter: settings.showSectionHeaders)
    }

    // MARK: Header

    private var header: some View {
        @Bindable var state = state
        return VStack(alignment: .leading, spacing: 16) {
            SidebarTitle(title: title)
            if findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "menu.scores.find")
                    .transition(.opacity)
            }
            if showsSegments {
                IconSegmentBar(items: ScoresSegment.items, selection: $state.segment)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 0)
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            List {
                header
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                if derived.sections.isEmpty {
                    ForEach(derived.visible) { row($0) }
                } else {
                    ForEach(derived.sections) { section in
                        Section {
                            if !recentOnly || !collapsedRecents.contains(section.letter) {
                                ForEach(section.rows) { row($0) }
                            }
                        } header: {
                            sectionHeader(section.letter)
                                .padding(.leading, 20)
                                .padding(.bottom, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panel.sidebar)
                                .listRowInsets(EdgeInsets())
                        }
                        .id(section.letter)
                    }
                }
                if derived.visible.isEmpty { emptyRow }
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
            .revealsFindOnPull($findRevealed)
            .refreshable { await app.rescan() }
            .overlay(alignment: .trailing) {
                if settings.showIndexStrip, !recentOnly, !derived.sections.isEmpty, query.isEmpty {
                    let letters = derived.sections.map(\.letter)
                    let select = { (letter: String) in proxy.scrollTo(letter, anchor: .top) }
                    Group {
                        if showsSegments {
                            AlphabetIndexStrip(letters: letters, letterHeight: 24, fontSize: 11, onSelect: select)
                                .padding(.top, 176)
                                .padding(.bottom, 64)
                        } else {
                            AlphabetIndexStrip(letters: letters, onSelect: select)
                                .padding(.vertical, 120)
                        }
                    }
                    .padding(.trailing, 4)
                }
            }
        }
    }

    @ViewBuilder
    private func sectionHeader(_ name: String) -> some View {
        if recentOnly {
            Button {
                if collapsedRecents.contains(name) { collapsedRecents.remove(name) } else { collapsedRecents.insert(name) }
            } label: {
                HStack {
                    PanelSectionHeader(title: name, size: 17)
                    Spacer()
                    Image(systemName: collapsedRecents.contains(name) ? "chevron.right" : "chevron.down")
                        .foregroundStyle(Theme.panel.secondaryText)
                        .padding(.trailing, 26)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            PanelSectionHeader(title: name)
        }
    }

    private var emptyRow: some View {
        Text(query.isEmpty ? (filter.isActive ? "No scores match the filters." : "No scores") : "No results for \u{201C}\(query)\u{201D}")
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.secondaryText)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 30)
            .listRowSeparator(.hidden)
            .panelListRow()
    }

    private func row(_ score: Score) -> some View {
        let isSelected = score.id.map(selection.contains) ?? false
        return ScoreRowView(
            score: score, isEditing: isEditing, isSelected: isSelected, showsTempo: state.sort == .tempo,
            onOpen: { activate(score) }, onInfo: { shell.showMetadata(for: [score]) }
        )
        .panelListRow(insetLeading: 20)
        .padding(.trailing, recentOnly ? 11 : 35)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [score] }
                .disabled(Restrictions.preventsDeleting)
            ScoreShareButton(score: score)
                .tint(Theme.panel.swipeAction)
        }
        .scoreContextMenu(for: score, url: app.store.fileURL(for: score)) { contextMenu(for: score) }
    }

    private func activate(_ score: Score) {
        guard isEditing else {
            app.open(score, queue: flipQueue)
            return
        }
        guard let id = score.id else { return }
        selection.toggle(id)
    }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            header.padding(.horizontal, 20)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 2), spacing: 20) {
                ForEach(derived.visible) { score in
                    ScoreGridCell(
                        score: score, isEditing: isEditing,
                        isSelected: score.id.map(selection.contains) ?? false,
                        showsTempo: state.sort == .tempo
                    ) { shell.showMetadata(for: [score]) }
                    .rowAction { activate(score) }
                    .accessibilityIdentifier("menu.scores.cell.\(score.title)")
                    .scoreContextMenu(for: score, url: app.store.fileURL(for: score)) { contextMenu(for: score) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 90)
        }
        .revealsFindOnPull($findRevealed)
        .refreshable { await app.rescan() }
    }

    // MARK: Menus

    @ViewBuilder
    private func contextMenu(for score: Score) -> some View {
        Button("Open", systemImage: "doc") { app.open(score, queue: flipQueue) }
        Button("Open in New Tab", systemImage: "plus.square.on.square") {
            app.open(score, queue: flipQueue, inNewTab: true)
        }
        Button("Info", systemImage: "info.circle") { shell.showMetadata(for: [score]) }
        Menu("Add to Setlist", systemImage: "music.note.list") {
            ForEach(library.setlists.filter { !$0.isFolder }) { setlist in
                Button(setlist.title) { add([score], to: setlist) }
            }
        }
        ScoreShareButton(score: score)
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [score] }
                .disabled(Restrictions.preventsDeleting)
    }

    @ViewBuilder
    private var viewActions: some View {
        @Bindable var state = state
        Section("Sorting") {
            ForEach(ScoreSort.allCases) { sort in
                MenuChoice(title: sort.title, symbol: sort.symbol, value: sort, selection: $state.sort)
            }
        }
        Section("Filters") {
            if filter.isActive {
                Button("Edit", systemImage: "ellipsis") { shell.present(.filters, keepingMenu: true) }
                    .accessibilityIdentifier("menu.scores.filters")
                Button("Reset", systemImage: "xmark.square", role: .destructive) { shell.panels.scoreFilter = ScoreFilter() }
            } else {
                Button("Filters", systemImage: "line.3.horizontal.decrease.circle") {
                    shell.present(.filters, keepingMenu: true)
                }
                .accessibilityIdentifier("menu.scores.filters")
            }
        }
        LayoutMenuSection(selection: $state.layout)
    }

    @ViewBuilder
    private var editActions: some View {
        let chosen = selectedScores
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection.selectAll(derived.visible.compactMap(\.id)) }
            Button("Select None", systemImage: "circle") { selection = ScoreSelection() }
        }
        Section {
            Button("New Tab", systemImage: "plus.square.on.square") {
                if let first = chosen.first { app.open(first, queue: chosen, inNewTab: true) }
            }
            .disabled(chosen.isEmpty)
        }
        Section {
            ShareLink(items: chosen.map { app.store.fileURL(for: $0) }) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(chosen.isEmpty)
            Button("Edit", systemImage: "info.circle") { shell.showMetadata(for: chosen) }
                .disabled(chosen.isEmpty)
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.urls = chosen.map { app.store.fileURL(for: $0) }
            }
            .disabled(chosen.isEmpty)
            Button("Fetch", systemImage: "arrow.down.doc") { Task { await app.fetchEmbeddedMetadata(chosen) } }
                .disabled(chosen.isEmpty)
            Button("Clone", systemImage: "plus.square.on.square") { Task { await app.duplicate(chosen) } }
                .disabled(chosen.isEmpty)
            Button("Merge", systemImage: "arrow.triangle.merge") {
                guard let first = chosen.first else { return }
                mergeTitle = "\(first.title) (merged)"
                pendingMerge = chosen
            }
            .disabled(chosen.count < 2)
        }
        Section {
            if let recent = recentSetlist {
                Button("Add To \u{201C}\(recent.title)\u{201D}", systemImage: "text.badge.checkmark") { add(chosen, to: recent) }
                    .disabled(chosen.isEmpty)
            }
            Menu("Add To Setlist\u{2026}", systemImage: "text.badge.plus") {
                ForEach(library.setlists.filter { !$0.isFolder }) { setlist in
                    Button(setlist.title) { add(chosen, to: setlist) }
                }
            }
            .disabled(chosen.isEmpty)
        }
        Section {
            Menu {
                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = chosen }
                Button("Cancel", role: .cancel) {}
            } label: {
                Label("Delete\u{2026}", systemImage: "trash")
            }
            .disabled(chosen.isEmpty || Restrictions.preventsDeleting)
        }
    }

    private var recentSetlist: Setlist? {
        let id = Int64(UserDefaults.standard.integer(forKey: TitleMenu.recentSetlistKey))
        return library.setlists.first { $0.id == id && !$0.isFolder }
    }

    private var bottomBar: some View { ScoresBottomBar() }

    private func add(_ scores: [Score], to setlist: Setlist) {
        guard let setlistID = setlist.id else { return }
        let collections = app.collections
        let ids = scores.compactMap(\.id)
        UserDefaults.standard.set(Int(setlistID), forKey: TitleMenu.recentSetlistKey)
        Task { try? await collections.append(scoreIDs: ids, to: setlistID) }
    }
}

struct ScoresBottomBar: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        SidebarBottomBar {
            GlassButtonGroup {
                GlassIcon(symbol: "tray.and.arrow.down", label: "Import", identifier: "menu.scores.import") {
                    shell.showingImporter = true
                }
                Menu {
                    Section("Libraries") {
                        Button("Library", systemImage: "checkmark") {}
                    }
                    Button("Recently Deleted", systemImage: "trash") { shell.present(.backups) }
                } label: {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 21))
                        .foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 46, height: 46)
                }
                .accessibilityLabel("Libraries")
                .accessibilityIdentifier("menu.scores.libraries")
            }
        }
    }
}

extension View {
    @ViewBuilder
    func revealsFindOnPull(_ revealed: Binding<Bool>) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                if offset < -12, !revealed.wrappedValue {
                    withAnimation(.easeOut(duration: 0.2)) { revealed.wrappedValue = true }
                } else if offset > 130, revealed.wrappedValue {
                    revealed.wrappedValue = false
                }
            }
        } else {
            onAppear { revealed.wrappedValue = true }
        }
    }
}
