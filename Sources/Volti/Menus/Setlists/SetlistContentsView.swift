import SwiftUI

struct SetlistContentsView: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var findRevealed = false
    @State private var query = ""
    @State private var isEditing = false
    @State private var selection = Set<Int64>()
    @State private var editorRequest: EditorRequest?
    @State private var sort = SetlistItemSort.manual
    @State private var shuffleSeed = UInt64.random(in: .min ... .max)
    @AppStorage("setlistContentsLayout") private var layoutRaw = ScoreLayout.list.rawValue

    private var layout: Binding<ScoreLayout> {
        Binding(get: { ScoreLayout(rawValue: layoutRaw) ?? .list }, set: { layoutRaw = $0.rawValue })
    }

    private var filter: SetlistContentFilter { shell.setlistsMenu.contentFilter }

    private var items: [SetlistItem] { order.rows }

    private var order: SetlistItemSort.Order<SetlistItem> {
        sort.arrange(filteredItems, library: library, seed: shuffleSeed,
                     scoreID: \.scoreID, placeholder: \.placeholderTitle, identity: { $0.id.hashValue })
    }
    private var filteredItems: [SetlistItem] {
        let activeFilter = library.scoreFilter(filter)
        let all = library.items(in: setlist.id)
        guard activeFilter.isActive || !query.isEmpty else { return all }
        return all.filter { item in
            let score = library.score(id: item.scoreID)
            guard query.isEmpty || (score?.title ?? item.placeholderTitle ?? "").localizedCaseInsensitiveContains(query)
            else { return false }
            return activeFilter.matches(score)
        }
    }
    private func playback(for item: SetlistItem) -> SetlistPlayback? {
        SetlistPlayback(setlist: items, playing: item, resolve: { library.score(id: $0) })
    }
    private var showsGrid: Bool { layout.wrappedValue == .grid }
    private var reorderable: Bool { sort == .manual && !showsGrid && !filter.isActive && query.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "setlist", onBack: app.isSecondaryWindow ? nil : { shell.setlistsMenu.path.removeLast() }, isEditing: $isEditing,
                           moreIsHighlighted: filter.isActive) {
                if isEditing { editActions } else { moreActions }
            }
            .overlay(alignment: .leading) {
                if app.isSecondaryWindow {
                    CircleIconButton(symbol: "plus", label: "Add Items", iconSize: 22, fill: Theme.panel.floatingControl) { edit(replacing: nil) }
                        .accessibilityIdentifier("menu.setlist.add")
                        .padding(.leading, 10)
                }
            }
            .offset(y: app.isSecondaryWindow ? -4 : 0)
            ScrollViewReader { proxy in
                let displayed = order
                Group {
                    if showsGrid { grid(displayed) } else { list(displayed) }
                }
                .setlistRefresh(sort, seed: $shuffleSeed)
                .revealsFindOnPull($findRevealed)
                .menuFind(.setlists(setlist.id), reveal: $findRevealed, proxy: proxy)
                .overlay(alignment: .trailing) { indexStrip(displayed.sections, proxy: proxy) }
            }
        }
        .overlay(alignment: .bottom) {
            if !app.isSecondaryWindow {
                SidebarBottomBar { height in
                    GlassCircleButton(symbol: "plus", label: "Add Items", identifier: "menu.setlist.add", size: height) { edit(replacing: nil) }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear { shell.setlistsMenu.contentFilter = SetlistContentFilter() }
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .onChange(of: sort) { if sort == .shuffle { shuffleSeed = .random(in: .min ... .max) } }
        .fullScreenCover(item: $editorRequest, onDismiss: { shell.setlistsMenu.editingItems = false }) {
            SetlistEditor(destination: $0.destination, replacingItemID: $0.replacingItemID)
        }
    }

    private var showsFind: Bool { app.isSecondaryWindow || findRevealed || !query.isEmpty }

    private var header: some View {
        VStack(spacing: app.isSecondaryWindow ? 9 : 12) {
            SidebarTitle(title: setlist.title, lineLimit: 1, subtitle: library.activeLibrary?.title)
            if showsFind {
                FindField(text: $query, identifier: "menu.setlist.find", glass: app.isSecondaryWindow)
            }
        }
        .id(FindAnchor.top)
    }

    @ViewBuilder
    private func indexStrip(_ sections: [IndexedSection<SetlistItem>], proxy: ScrollViewProxy) -> some View {
        if settings.showIndexStrip, AlphabetIndexLayout.isVisible(
            sectionCount: sections.count, dots: sort.usesDots, searching: !query.isEmpty
        ) {
            MenuSectionIndex(sections: sections, proxy: proxy, showsHeaders: settings.showSectionHeaders,
                             dots: sort.usesDots, primary: true)
        }
    }

    private func list(_ displayed: SetlistItemSort.Order<SetlistItem>) -> some View {
        let scope = library.membership
        return List {
            header
                .padding(.top, showsFind ? 4 : 5)
                .padding(.bottom, showsFind ? 6 : 7)
                .listRowSeparator(.hidden)
                .panelListRow(insetLeading: 20)
                .padding(.trailing, 20)
            displayed.listRows(showHeaders: settings.showSectionHeaders) { rows in
                ForEach(rows) { item in
                    row(item)
                        .frame(minHeight: 56)
                        .panelListRow(insetLeading: 20, highlight: shell.revealTint(for: item.id, in: .setlists(setlist.id)))
                        .padding(.trailing, app.isSecondaryWindow ? 12 : 11)
                }
                .onMove(perform: reorderable ? { move(rows, in: scope, from: $0, to: $1) } : nil)
            }
            Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
        }
        .darkPanelList()
        .environment(\.editMode, Binding<EditMode>.constant(isEditing && reorderable ? .active : .inactive))
    }

    private func grid(_ displayed: SetlistItemSort.Order<SetlistItem>) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                header
                    .padding(.top, 5.5)
                    .padding(.bottom, 15.5)
                    .padding(.horizontal, 20)
                if !settings.showSectionHeaders || displayed.sections.isEmpty {
                    gridRows(displayed.rows)
                } else {
                    ForEach(displayed.sections) { section in
                        PanelSectionHeader(title: section.letter, size: 17)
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
    }

    private func gridRows(_ rows: [SetlistItem]) -> some View {
        ScoreGrid(compact: shell.panels.sidebarWidth < SidebarLayout.standard) {
            ForEach(rows) { item in
                gridCell(item)
                    .background(shell.revealTint(for: item.id, in: .setlists(setlist.id)) ?? Color.clear)
            }
        }
    }

    @ViewBuilder
    private func gridCell(_ item: SetlistItem) -> some View {
        let score = library.score(id: item.scoreID)
        let isSelected = item.id.map(selection.contains) ?? false
        if let score {
            ScoreGridCell(
                score: score, isEditing: isEditing, isSelected: isSelected,
                isCurrent: tabs.isCurrent(score, in: item)
            ) { inspect(score, in: item) }
            .rowAction { activate(item, score: score) }
            .accessibilityAddTraits(isEditing && isSelected ? .isSelected : [])
            .accessibilityIdentifier("menu.setlist.cell.\(score.title)")
            .scoreContextMenu(for: score, in: app) { itemMenu(item, score: score) }
        } else {
            ScoreGridCell(
                score: nil, placeholder: item.placeholderTitle, isEditing: isEditing, isSelected: isSelected
            ) { edit(replacing: item) }
            .rowAction { activate(item, score: nil) }
            .accessibilityAddTraits(isEditing && isSelected ? .isSelected : [])
            .setlistContextMenu(item, score: nil, in: app) { itemMenu(item, score: nil) }
        }
    }

    @ViewBuilder
    private var moreActions: some View {
        Section("Sorting") {
            ForEach(sort.choices(in: library.scoreSorts)) { choice in
                MenuChoice(title: choice.title, symbol: choice.symbol, value: choice, selection: $sort)
            }
        }
        FiltersMenuSection(isActive: filter.isActive, identifier: "menu.setlist.filters") {
            shell.present(.setlistFilters, keepingMenu: true)
        } reset: {
            shell.setlistsMenu.contentFilter = SetlistContentFilter()
        }
        LayoutMenuSection(selection: layout)
    }

    @ViewBuilder
    private var editActions: some View {
        let scope = library.membership
        let all = library.unsortedItems(in: setlist.id)
        let chosen = items.filter { $0.id.map(selection.contains) ?? false }
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection = Set(items.compactMap(\.id)) }
            Button("Select None", systemImage: "circle") { selection = [] }
        }
        Section {
            Button("Move to Top", systemImage: "arrow.up.to.line") { relocate(chosen, among: all, in: scope, toTop: true) }
                .disabled(chosen.isEmpty)
            Button("Move to Bottom", systemImage: "arrow.down.to.line") { relocate(chosen, among: all, in: scope, toTop: false) }
                .disabled(chosen.isEmpty)
            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove(chosen, in: scope) }
                .disabled(chosen.isEmpty)
        }
    }

    private func row(_ item: SetlistItem) -> some View {
        let scope = library.membership
        let score = library.score(id: item.scoreID)
        let isSelected = item.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            Button { activate(item, score: score) } label: {
                HStack(spacing: 0) {
                    if isEditing {
                        SelectionCircle(isSelected: isSelected)
                            .frame(width: 24)
                            .padding(.trailing, 16)
                    }
                    ScoreRowLabel(score: score, placeholder: item.placeholderTitle,
                                  isCurrent: tabs.isCurrent(score, in: item))
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isEditing && isSelected ? .isSelected : [])
            .accessibilityIdentifier("menu.setlist.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
            if !isEditing {
                if let score {
                    InfoButton(symbol: score.rowInfoSymbol, identifier: "menu.setlist.info") { inspect(score, in: item) }
                } else if item.scoreID == nil {
                    InfoButton(symbol: "location.circle", identifier: "menu.setlist.fillPlaceholder") {
                        edit(replacing: item)
                    }
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { remove([item], in: scope) } label: {
                PanelActionLabel("Remove", systemImage: "minus.circle")
            }
            .tint(Theme.panel.removeAction)
            shareButton(item, score: score)
                .tint(Theme.panel.shareAction)
        }
        .setlistContextMenu(item, score: score, in: app) { itemMenu(item, score: score) }
    }

    @ViewBuilder
    private func shareButton(_ item: SetlistItem, score: Score?) -> some View {
        if let score {
            ScoreShareButton(score: score)
        } else if item.scoreID == nil, let label = item.placeholderTitle {
            ScoreShareButton(source: .placeholder(label))
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: SetlistItem, score: Score?) -> some View {
        let scope = library.membership
        let all = library.unsortedItems(in: setlist.id)
        if let score {
            ScoreOpenButtons(score: score) { playback(for: item)?.scoreQueue }
            Divider()
        }
        shareButton(item, score: score)
        if let score {
            Button("Edit", systemImage: score.isItemBookmark ? "info.circle" : score.rowInfoSymbol) { inspect(score, in: item) }
        }
        Button("Copy", systemImage: "doc.on.doc") { shell.setlistsMenu.clipboard = [item] }
        Button("Cut", systemImage: "scissors") {
            // A missing score can stay in its setlist, but Paste cannot recreate it.
            if let id = item.scoreID, library.score(id: id) == nil {
                app.errorMessage = CollectionsStore.ItemError.unavailable.localizedDescription
                return
            }
            shell.setlistsMenu.clipboard = [item]
            remove([item], in: scope)
        }
        if !shell.setlistsMenu.clipboard.isEmpty {
            Button("Paste", systemImage: "doc.on.clipboard") { paste() }
        }
        Button("Replace", systemImage: "plusminus") { edit(replacing: item) }
        Menu("Move", systemImage: "arrow.up.arrow.down") {
            Button("To Top", systemImage: "arrow.up.to.line") { relocate([item], among: all, in: scope, toTop: true) }
            Button("To Bottom", systemImage: "arrow.down.to.line") { relocate([item], among: all, in: scope, toTop: false) }
        }
        Divider()
        Menu {
            Button("Remove", systemImage: "scissors", role: .destructive) { remove([item], in: scope) }
            Button("Cancel", systemImage: "arrow.counterclockwise") {}.tint(Theme.panel.primaryText)
        } label: {
            Label("Remove…", systemImage: "scissors").foregroundStyle(Theme.status.destructive)
        }
        .tint(Theme.status.destructive)
    }

    private func paste() {
        let collections = app.collections
        let target = library.membership.destination(for: setlist)
        let copied = shell.setlistsMenu.clipboard
        Task {
            do { try await collections.paste(copied, into: target) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func edit(replacing item: SetlistItem?) {
        guard !app.restoringLibrary else { return }
        shell.setlistsMenu.editingItems = true
        editorRequest = EditorRequest(destination: library.membership.destination(for: setlist), replacingItemID: item?.id)
    }

    private func activate(_ item: SetlistItem, score: Score?) {
        if isEditing {
            guard let id = item.id else { return }
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else if let cursor = playback(for: item) {
            if let queue = cursor.scoreQueue {
                app.open(queue.current, playback: queue, startPage: queue.current.readerStartPage)
            }
            else { app.openPlaceholder(cursor) }
        }
    }

    private func inspect(_ score: Score, in item: SetlistItem) {
        if score.isBookmark && !score.isItemBookmark { edit(replacing: item) }
        else { shell.showMetadata(for: [score]) }
    }

    private func remove(_ removed: [SetlistItem], in scope: LibrarySnapshot) {
        guard !app.restoringLibrary else { return }
        selection.subtract(removed.compactMap(\.id))
        let collections = app.collections
        let target = scope.destination(for: setlist)
        Task {
            do { try await collections.removeItems(removed, from: target) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func move(_ rows: [SetlistItem], in scope: LibrarySnapshot, from source: IndexSet, to destination: Int) {
        guard reorderable else { return }
        var ordered = rows
        ordered.move(fromOffsets: source, toOffset: destination)
        reorder(ordered, in: scope)
    }

    private func relocate(_ moved: [SetlistItem], among all: [SetlistItem], in scope: LibrarySnapshot, toTop: Bool) {
        let moving = Set(moved)
        let rest = all.filter { !moving.contains($0) }.sorted { $0.position < $1.position }
        sort = .manual
        reorder(toTop ? moved + rest : rest + moved, in: scope)
    }

    private func reorder(_ rows: [SetlistItem], in scope: LibrarySnapshot) {
        let collections = app.collections
        let target = scope.destination(for: setlist)
        Task {
            do { try await collections.reorderItems(rows, in: target) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }
}

private struct EditorRequest: Identifiable {
    let id = UUID()
    let destination: SetlistDestination
    let replacingItemID: Int64?
}

private extension View {
    @ViewBuilder
    func setlistContextMenu<Actions: View>(_ item: SetlistItem, score: Score?, in app: AppModel,
                                           @ViewBuilder actions: @escaping () -> Actions) -> some View {
        if item.scoreID == nil, let title = item.placeholderTitle {
            contextMenu {
                actions().environment(app.shell).tint(Theme.panel.primaryText)
            } preview: {
                Text(verbatim: title)
                    .font(.system(size: 9, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                    .frame(width: 212, height: 192)
                    .frame(width: 232, height: 302, alignment: .top)
                    .background(Theme.page.paper)
            }
        } else {
            pageContextMenu(score: score, page: score?.coverPage ?? 0, in: app, actions: actions)
        }
    }
}
