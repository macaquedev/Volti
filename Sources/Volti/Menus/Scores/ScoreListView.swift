import SwiftUI

struct ScoreListView: View {
    let title: String
    let scores: [Score]
    var recentOnly = false
    var isRoot = false
    var onBack: (() -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @State private var isEditing = false
    @State private var selection = ScoreSelection()
    @State private var pendingMerge: [Score] = []
    @State private var query = ""
    @State private var findRevealed = false
    @State private var derived = ScoreListDerived()
    @State private var pendingDelete: [Score] = []
    @State private var headerOffset: CGFloat = 0
    @State private var collapsedRecents = Set<String>()

    private var state: ScoresMenuState { shell.scoresMenu }
    private var filter: ScoreFilter { app.library.scoreFilter(shell.panels.scoreFilter) }
    private var showsGrid: Bool { state.layout == .grid }
    private var floatingHeader: Bool {
        if #available(iOS 18, *) { return isRoot && !recentOnly && !showsGrid }
        return false
    }
    private var usesPinnedSegments: Bool { floatingHeader && !app.isSecondaryWindow }
    private var showingFind: Bool { findRevealed || !query.isEmpty }
    private var compactTitle: Bool {
        floatingHeader && ScoreListLayout.pinsSegments(at: headerOffset, showingFind: false)
    }
    private var segmentsPinned: Bool {
        usesPinnedSegments && ScoreListLayout.pinsSegments(at: headerOffset, showingFind: showingFind)
    }
    private var flipQueue: [Score] { FlipScope.browsingQueue(derived.visible) }
    private var selectedScores: [Score] { selection.selected(in: derived.visible) }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "scores", onBack: onBack, isEditing: $isEditing, moreIsHighlighted: filter.isActive) {
                if isEditing { editActions } else { viewActions }
            }
            .overlay(alignment: .leading) {
                if compactTitle {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.panel.primaryText)
                        .padding(.leading, 20)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .offset(y: floatingHeader ? -4 : 0)
            if showsGrid {
                ScrollViewReader { proxy in
                    grid.overlay(alignment: .trailing) { menuIndex(proxy) }
                        .menuFind(.scores(root: isRoot), reveal: $findRevealed, proxy: proxy)
                }
            } else { list }
        }
        .overlay(alignment: .bottom) { if !app.isSecondaryWindow { ScoresBottomBar() } }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: recompute)
        .onChange(of: scores) { recompute() }
        .onChange(of: query) { recompute() }
        .onChange(of: state.sort) { recompute() }
        .onChange(of: recentOnly) { recompute() }
        .onChange(of: filter) { recompute() }
        .onChange(of: app.library.ignoreArticles) { recompute() }
        .onChange(of: isEditing) { if !isEditing { selection = ScoreSelection() } }
        .modifier(ScoreMergePrompt(pending: $pendingMerge, isEditing: $isEditing))
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete \(pendingDelete[0].title)?" : "Delete \(pendingDelete.count) items?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible, presenting: pendingDelete
        ) { doomed in
            Button("Delete", role: .destructive) {
                selection = ScoreSelection()
                Task { await app.moveToTrash(doomed) }
            }
        } message: { _ in
            Text("Deleted items stay in Recently Deleted (Tools ▸ Backup) for 7 days.")
        }
    }

    private func recompute() {
        derived = .make(
            scores: scores, sort: state.sort, recentOnly: recentOnly, query: query, filter: filter,
            groupsByLetter: true, ignoreArticles: app.library.ignoreArticles)
    }

    // MARK: Header

    private func segments(textOutset: CGFloat = 0) -> some View {
        @Bindable var state = state
        return IconSegmentBar(items: ScoresSegment.items, selection: $state.segment, textOutset: textOutset)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !usesPinnedSegments { SidebarTitle(title: title, subtitle: app.library.activeLibrary?.title) }
            if showingFind {
                FindField(text: $query, identifier: "menu.scores.find", capitalization: .sentences)
                    .transition(.opacity)
            }
            if isRoot && !app.isSecondaryWindow {
                segments(textOutset: 12)
                    .opacity(segmentsPinned ? 0 : 1)
                    .allowsHitTesting(!segmentsPinned)
                    .accessibilityHidden(segmentsPinned)
            }
        }
        .padding(.top, floatingHeader ? 0 : 4)
        .id(FindAnchor.top)
    }

    // MARK: List

    private var letterHeaders: MenuSectionHeaders {
        if recentOnly { return .default }
        if !isRoot && settings.sectionHeaders == .prominent { return .default }
        return settings.sectionHeaders
    }

    private var showsAlphabetIndex: Bool {
        settings.showIndexStrip && !recentOnly && !derived.sections.isEmpty && query.isEmpty
    }

    private var headerBottomPadding: CGFloat {
        guard usesPinnedSegments, !derived.sections.isEmpty else { return 0 }
        switch letterHeaders {
        case .hidden: return 11
        case .default: return -7
        case .prominent: return 0
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List {
                header
                    .padding(.bottom, headerBottomPadding)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                if derived.sections.isEmpty || letterHeaders == .hidden {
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
            .transformEnvironment(\.defaultMinListRowHeight) { height in
                if floatingHeader { height = 0 }
            }
            .darkPanelList()
            .safeAreaInset(edge: .top, spacing: 0) {
                if usesPinnedSegments {
                    SidebarTitle(title: title, subtitle: app.library.activeLibrary?.title)
                        .padding(.horizontal, 20)
                        .offset(y: -headerOffset)
                        .frame(height: ScoreListLayout.topInset, alignment: .top)
                        .clipped()
                        .allowsHitTesting(false)
                        .accessibilityHidden(compactTitle)
                }
            }
            .revealsFindOnPull($findRevealed, headerOffset: floatingHeader ? $headerOffset : nil)
            .menuFind(.scores(root: isRoot), reveal: $findRevealed, proxy: proxy)
            .refreshable { await app.rescan() }
            .overlay(alignment: .top) {
                if segmentsPinned {
                    segments().padding(.top, ScoreListLayout.pinnedTop)
                }
            }
            .overlay(alignment: .trailing) { menuIndex(proxy) }
        }
    }

    @ViewBuilder
    private func menuIndex(_ proxy: ScrollViewProxy) -> some View {
        if showsAlphabetIndex {
            let letters = derived.sections.map(\.letter)
            let select = { (letter: String) in
                if letterHeaders == .hidden {
                    // The flat list has score IDs but no section anchors.
                    if let first = derived.sections.first(where: { $0.letter == letter })?.rows.first {
                        proxy.scrollTo(first.id, anchor: .top)
                    }
                } else {
                    proxy.scrollTo(letter, anchor: .top)
                }
            }
            Group {
                if isRoot {
                    AlphabetIndexStrip(letters: letters, letterHeight: 24, fontSize: 11, onSelect: select)
                        .padding(.top, app.isSecondaryWindow ? 116 : 176)
                        .padding(.bottom, 64)
                } else {
                    AlphabetIndexStrip(letters: letters, onSelect: select)
                        .padding(.vertical, 120)
                }
            }
            .padding(.trailing, 4)
        } else {
            dotIndex(proxy)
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
        } else if letterHeaders == .prominent {
            Text(name)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.panel.primaryText)
                .textCase(nil)
        } else {
            PanelSectionHeader(title: name, size: 17)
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
        let isSelected = selection.contains(score.id)
        let separatorInset: CGFloat = isRoot && !app.isSecondaryWindow && showsAlphabetIndex ? 30 : 20
        return ScoreRowView(
            score: score, isEditing: isEditing, isSelected: isSelected,
            isCurrent: app.tabs.isCurrent(score),
            onOpen: { activate(score) }, onInfo: { shell.showMetadata(for: [score]) }
        )
        .panelListRow(insetLeading: 20, selected: isEditing && isSelected,
                      highlight: shell.revealTint(for: score.id, in: .scores(root: isRoot)))
        .padding(.trailing, recentOnly ? 11 : 35)
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - separatorInset }
        .scoreSwipeActions(for: score, in: app)
        .scoreContextMenu(for: score, in: app) { contextMenu(for: score) }
    }

    private func activate(_ score: Score) {
        guard isEditing else {
            app.open(score, queue: flipQueue, startPage: score.readerStartPage)
            return
        }
        selection.toggle(score.id)
    }

    @ViewBuilder
    private func dotIndex(_ proxy: ScrollViewProxy) -> some View {
        if isRoot, !recentOnly, settings.showIndexStrip, state.sort != .title,
           query.isEmpty, !derived.visible.isEmpty {
            GeometryReader { geometry in
                let pitch = min(ScoreDotIndex.pitch, geometry.size.height / CGFloat(ScoreDotIndex.count))
                VStack(spacing: 0) {
                    ForEach(0..<ScoreDotIndex.count, id: \.self) { _ in
                        Circle().fill(Theme.panel.accent)
                            .frame(width: 6, height: 6)
                            .frame(width: 22, height: pitch)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    guard pitch > 0, let index = ScoreDotIndex.target(
                        at: value.location.y / pitch, itemCount: derived.visible.count) else { return }
                    proxy.scrollTo(derived.visible[index].id, anchor: .top)
                })
                .frame(maxHeight: .infinity)
            }
            .frame(width: 22)
            .padding(.top, 176)
            .padding(.bottom, 64)
            .padding(.trailing, 4)
            .accessibilityIdentifier("menu.indexStrip")
        }
    }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                header.padding(.horizontal, 20).padding(.top, 3)
                if recentOnly || derived.sections.isEmpty || letterHeaders == .hidden {
                    gridRows(derived.visible).padding(.top, 16)
                } else {
                    ForEach(derived.sections) { section in
                        sectionHeader(section.letter)
                            .padding(.leading, 20)
                            .padding(.bottom, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 66.5)
                            .id(section.letter)
                        gridRows(section.rows)
                    }
                }
            }
            .padding(.bottom, 90)
        }
        .revealsFindOnPull($findRevealed)
        .refreshable { await app.rescan() }
    }

    private func gridRows(_ rows: [Score]) -> some View {
        ScoreGrid(compact: shell.panels.sidebarWidth < SidebarLayout.standard) {
            ForEach(rows) { score in
                ScoreGridCell(
                    score: score, isEditing: isEditing,
                    isSelected: selection.contains(score.id),
                    isCurrent: app.tabs.isCurrent(score), separatesReference: true
                ) { shell.showMetadata(for: [score]) }
                .background(shell.revealTint(for: score.id, in: .scores(root: isRoot)) ?? Color.clear)
                .rowAction { activate(score) }
                .accessibilityIdentifier("menu.scores.cell.\(score.title)")
                .scoreContextMenu(for: score, in: app) { contextMenu(for: score) }
            }
        }
    }

    // MARK: Menus

    @ViewBuilder
    private func contextMenu(for score: Score) -> some View {
        scoreActions([score], context: score)
    }

    @ViewBuilder
    private var viewActions: some View {
        @Bindable var state = state
        Section("Sorting") {
            ForEach(ScoreSort.allCases) { sort in
                MenuChoice(title: sort.title, symbol: sort.symbol, value: sort, selection: $state.sort)
            }
        }
        FiltersMenuSection(isActive: filter.isActive, identifier: "menu.scores.filters") {
            shell.present(.filters, keepingMenu: true)
        } reset: {
            shell.panels.scoreFilter = SetlistContentFilter()
        }
        LayoutMenuSection(selection: $state.layout)
    }

    @ViewBuilder
    private var editActions: some View {
        let chosen = selectedScores
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection.selectAll(derived.visible) }
            Button("Select None", systemImage: "circle") { selection = ScoreSelection() }
        }
        scoreActions(chosen)
    }

    @ViewBuilder
    private func scoreActions(_ chosen: [Score], context: Score? = nil) -> some View {
        if chosen.count == 1, let score = chosen.first {
            Section {
                ScoreOpenButtons(score: score) {
                    PlaybackQueue(context == nil ? chosen : flipQueue, playing: score)
                }
            }
        }
        Section {
            if let context {
                ScoreShareButton(score: context)
            } else {
                OriginalPDFShareLink(scores: chosen, store: app.store)
            }
            Button("Edit", systemImage: "info.circle") { shell.showMetadata(for: chosen) }
                .disabled(chosen.isEmpty)
            Button("Copy", systemImage: "doc.on.clipboard") {
                ScoreClipboard.copy(chosen, in: app)
            }
            .disabled(chosen.isEmpty)
            Button("Fetch", systemImage: "doc.viewfinder") { Task { await app.fetchEmbeddedMetadata(chosen) } }
                .disabled(chosen.isEmpty)
            if chosen.count > 1 {
                Button("Merge", systemImage: "paperclip") { pendingMerge = chosen }
                    .accessibilityIdentifier("menu.scores.merge")
            }
            Button("Clone", systemImage: "plus.square.on.square") { Task { await app.duplicate(chosen) } }
                .disabled(chosen.isEmpty)
                .accessibilityIdentifier("menu.scores.clone")
        }
        Section {
            if let recent = app.recentSetlist {
                Button("Add To \u{201C}\(recent.title)\u{201D}", systemImage: "text.badge.checkmark") { app.addToSetlist(chosen, to: recent) }
                    .disabled(chosen.isEmpty)
            }
            Button("Add To Setlist…", systemImage: "text.badge.plus") { app.addToSetlist(chosen) }
                .disabled(chosen.isEmpty)
                .accessibilityIdentifier("menu.scores.addToSetlist")
        }
        Section {
            PanelDeleteMenu {
                if let context {
                    Task { await app.delete(context) }
                } else {
                    pendingDelete = chosen
                }
            }
            .disabled(chosen.isEmpty || Restrictions.preventsDeleting)
        }
    }
}

struct ScoresBottomBar: View {
    @Environment(ShellModel.self) private var shell
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    private func manage() { shell.present(.libraries, keepingMenu: true) }

    private var selection: Binding<ScoreLibrary?> {
        Binding(get: { library.activeLibrary }, set: { choice in
            guard choice != library.activeLibrary else { return }
            Task {
                do { try await app.store.selectLibrary(choice) }
                catch { app.errorMessage = error.localizedDescription }
            }
        })
    }

    var body: some View {
        SidebarBottomBar { height in
            GlassButtonGroup(height: height) {
                GlassIcon(symbol: "tray.and.arrow.down", label: "Import", identifier: "menu.scores.import") {
                    shell.showingImporter = true
                }
                if library.membership.libraries.isEmpty {
                    GlassIcon(symbol: "books.vertical", label: "Libraries", identifier: "menu.scores.libraries",
                              action: manage)
                } else {
                    Menu {
                        Section("Libraries") {
                            Picker("Libraries", selection: selection) {
                                Label("All Libraries", systemImage: "archivebox").tag(ScoreLibrary?.none)
                                ForEach(library.orderedLibraries) { item in
                                    Label(item.title, systemImage: "book.closed").tag(Optional(item))
                                }
                            }
                            .pickerStyle(.inline)
                        }
                        Button("Manage…", action: manage)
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
}

extension View {
    @ViewBuilder
    func revealsFindOnPull(_ revealed: Binding<Bool>, headerOffset: Binding<CGFloat>? = nil) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                if let headerOffset {
                    let value = ScoreListLayout.headerOffset(offset)
                    if value != headerOffset.wrappedValue { headerOffset.wrappedValue = value }
                }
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
