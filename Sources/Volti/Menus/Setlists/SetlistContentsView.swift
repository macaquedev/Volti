import SwiftUI

struct SetlistContentsView: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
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

    private var items: [SetlistItem] {
        sort.ordered(filteredItems, library: library, seed: shuffleSeed,
                     scoreID: \.scoreID, placeholder: \.placeholderTitle, identity: { $0.id.hashValue })
    }
    private var filteredItems: [SetlistItem] {
        let all = library.items(in: setlist.id).filter { item in
            query.isEmpty || (library.score(id: item.scoreID)?.title ?? item.placeholderTitle ?? "")
                .localizedCaseInsensitiveContains(query)
        }
        guard filter.isActive else { return all }
        let membership = library.setlistTitlesByScore()
        return all.filter { item in
            library.score(id: item.scoreID).map { filter.matches($0, setlistTitles: membership[$0.id ?? 0] ?? []) } ?? false
        }
    }
    private func open(_ item: SetlistItem, score: Score, inNewTab: Bool = false) {
        let playable = items.compactMap { entry in
            library.score(id: entry.scoreID).map { (entry.id, $0) }
        }
        app.open(score, queue: playable.map { $0.1 }, position: playable.firstIndex { $0.0 == item.id },
                 inNewTab: inNewTab)
    }
    private var showsGrid: Bool { layout.wrappedValue == .grid }
    private var reorderable: Bool { sort == .manual && !showsGrid && !filter.isActive && query.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "setlist", onBack: { SetlistsMenuState.remember(nil); shell.setlistsMenu.path.removeLast() }, isEditing: $isEditing,
                           moreIsHighlighted: filter.isActive) {
                if isEditing { editActions } else { moreActions }
            }
            Group {
                if showsGrid { grid } else { list }
            }
            .setlistRefresh(sort, seed: $shuffleSeed)
            .revealsFindOnPull($findRevealed)
        }
        .overlay(alignment: .bottom) {
            SidebarBottomBar {
                GlassCircleButton(symbol: "plus", label: "Add Items", identifier: "menu.setlist.add") { edit(replacing: nil) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { SetlistsMenuState.remember(setlist.id) }
        .onDisappear { shell.setlistsMenu.contentFilter = SetlistContentFilter() }
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .onChange(of: sort) { if sort == .shuffle { shuffleSeed = .random(in: .min ... .max) } }
        .fullScreenCover(item: $editorRequest) { SetlistEditor(setlist: setlist, replacingIndex: $0.replacingIndex) }
    }

    private var header: some View {
        VStack(spacing: 12) {
            SidebarTitle(title: setlist.title)
            if findRevealed || !query.isEmpty {
                FindField(text: $query, identifier: "menu.setlist.find")
            }
        }
    }

    private var list: some View {
            List {
                header
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                ForEach(items) { item in
                    row(item)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                }
                .onMove(perform: reorderable ? { move(from: $0, to: $1) } : nil)
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
            .environment(\.editMode, Binding<EditMode>.constant(isEditing && reorderable ? .active : .inactive))
    }

    private var grid: some View {
        ScrollView {
            header
                .padding(.top, 4)
                .padding(.bottom, 6)
                .padding(.horizontal, 20)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 2), spacing: 20) {
                ForEach(items) { item in gridCell(item) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 90)
        }
    }

    @ViewBuilder
    private func gridCell(_ item: SetlistItem) -> some View {
        let score = library.score(id: item.scoreID)
        let isSelected = item.id.map(selection.contains) ?? false
        if let score {
            ScoreGridCell(
                score: score, isEditing: isEditing, isSelected: isSelected, showsTempo: sort == .tempo,
                isCurrent: score.id == tabs.active?.score.id
            ) {
                shell.showMetadata(for: [score])
            }
            .rowAction { activate(item, score: score) }
            .accessibilityIdentifier("menu.setlist.cell.\(score.title)")
            .scoreContextMenu(for: score, url: app.store.fileURL(for: score)) { itemMenu(item, score: score) }
        } else {
            VStack(spacing: 8) {
                Rectangle().fill(Theme.page.paper)
                    .frame(width: 175, height: 82)
                    .overlay(alignment: .bottomTrailing) {
                        Button { edit(replacing: item) } label: {
                            Image(systemName: "location.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.white, Theme.panel.accent)
                                .padding(6)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Replace")
                    }
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                Text(item.placeholderTitle ?? "Missing score")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(2)
                    .frame(minHeight: 56, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .rowAction { activate(item, score: nil) }
            .contextMenu { itemMenu(item, score: nil) }
        }
    }

    @ViewBuilder
    private var moreActions: some View {
        Section("Sorting") {
            ForEach(SetlistItemSort.allCases) { choice in
                MenuChoice(title: choice.title, symbol: choice.symbol, value: choice, selection: $sort)
            }
        }
        Section("Filters") {
            if filter.isActive {
                Button("Edit", systemImage: "ellipsis") { shell.present(.setlistFilters, keepingMenu: true) }
                Button("Reset", systemImage: "xmark.square", role: .destructive) {
                    shell.setlistsMenu.contentFilter = SetlistContentFilter()
                }
            } else {
                Button("Filters", systemImage: "line.3.horizontal.decrease.circle") {
                    shell.present(.setlistFilters, keepingMenu: true)
                }
            }
        }
        LayoutMenuSection(selection: layout)
    }

    @ViewBuilder
    private var editActions: some View {
        let chosen = items.filter { $0.id.map(selection.contains) ?? false }
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection = Set(items.compactMap(\.id)) }
            Button("Select None", systemImage: "circle") { selection = [] }
        }
        Section {
            Button("Move to Top", systemImage: "arrow.up.to.line") { relocate(chosen, toTop: true) }
                .disabled(chosen.isEmpty)
            Button("Move to Bottom", systemImage: "arrow.down.to.line") { relocate(chosen, toTop: false) }
                .disabled(chosen.isEmpty)
            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove(chosen) }
                .disabled(chosen.isEmpty)
        }
    }

    private func row(_ item: SetlistItem) -> some View {
        let score = library.score(id: item.scoreID)
        let isSelected = item.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            Button { activate(item, score: score) } label: {
                HStack(spacing: 14) {
                    if isEditing { SelectionCircle(isSelected: isSelected) }
                    VStack(alignment: .leading, spacing: 26) {
                        Text(score?.title ?? item.placeholderTitle ?? "Missing score")
                            .font(.system(size: 17))
                            .foregroundStyle(titleColor(score))
                            .fixedSize(horizontal: false, vertical: true)
                        if let tempo = score?.tempo {
                            HStack(spacing: 4) {
                                Image(systemName: "metronome")
                                Text("\(tempo)")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.panel.secondaryText)
                        }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.setlist.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
            if !isEditing {
                if let score {
                    InfoButton(identifier: "menu.setlist.info") { shell.showMetadata(for: [score]) }
                } else {
                    InfoButton(symbol: "location.circle.fill", identifier: "menu.setlist.fillPlaceholder") {
                        edit(replacing: item)
                    }
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "minus.circle") { remove([item]) }
                .tint(Theme.panel.removeAction)
            if let score {
                ScoreShareButton(score: score)
                    .tint(Theme.panel.swipeAction)
            }
        }
        .contextMenu { itemMenu(item, score: score) }
    }

    @ViewBuilder
    private func itemMenu(_ item: SetlistItem, score: Score?) -> some View {
        if let score {
            Button("New Tab", systemImage: "plus.square.on.square") {
                open(item, score: score, inNewTab: true)
            }
            Button("New Window", systemImage: "macwindow.badge.plus") {
                open(item, score: score, inNewTab: true)
            }
            Divider()
            ScoreShareButton(score: score)
            Button("Edit", systemImage: "info.circle") { shell.showMetadata(for: [score]) }
        }
        Button("Copy", systemImage: "doc.on.doc") { shell.setlistsMenu.clipboard = [item] }
        Button("Cut", systemImage: "scissors") {
            shell.setlistsMenu.clipboard = [item]
            remove([item])
        }
        if !shell.setlistsMenu.clipboard.isEmpty {
            Button("Paste", systemImage: "doc.on.clipboard") { paste() }
        }
        Button("Replace", systemImage: "plusminus") { edit(replacing: item) }
        Menu("Move", systemImage: "arrow.up.arrow.down") {
            Button("To Top", systemImage: "arrow.up.to.line") { relocate([item], toTop: true) }
            Button("To Bottom", systemImage: "arrow.down.to.line") { relocate([item], toTop: false) }
        }
        Menu("Remove\u{2026}", systemImage: "scissors") {
            Button("Remove", systemImage: "scissors", role: .destructive) { remove([item]) }
            Button("Cancel", systemImage: "arrow.counterclockwise") {}
        }
    }

    private func paste() {
        let collections = app.collections
        let target = setlist.id
        let copied = shell.setlistsMenu.clipboard
        guard let target else { return }
        Task {
            for entry in copied {
                if let scoreID = entry.scoreID {
                    try? await collections.append(scoreIDs: [scoreID], to: target)
                } else if let title = entry.placeholderTitle {
                    try? await collections.appendPlaceholder(title, to: target)
                }
            }
        }
    }

    private func edit(replacing item: SetlistItem?) {
        let index = item.flatMap { target in library.items(in: setlist.id).firstIndex { $0.id == target.id } }
        editorRequest = EditorRequest(replacingIndex: index)
    }

    private func titleColor(_ score: Score?) -> Color {
        guard let score else { return Theme.panel.primaryText }
        return score.id == tabs.active?.score.id ? Theme.panel.accent : Theme.panel.primaryText
    }

    private func activate(_ item: SetlistItem, score: Score?) {
        if isEditing {
            guard let id = item.id else { return }
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else if let score {
            open(item, score: score)
        } else if let title = item.placeholderTitle {
            app.tabs.showPlaceholder(title)
            shell.dismissMenu()
            shell.controlsVisible = false
        }
    }

    private func remove(_ removed: [SetlistItem]) {
        let ids = removed.compactMap(\.id)
        selection.subtract(ids)
        let collections = app.collections
        Task {
            do { try await collections.removeItems(ids: ids) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard reorderable else { return }
        var ids = items.compactMap(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        reorder(ids)
    }

    private func relocate(_ moved: [SetlistItem], toTop: Bool) {
        let movedIDs = moved.compactMap(\.id)
        let moving = Set(movedIDs)
        let rest = library.items(in: setlist.id).compactMap(\.id).filter { !moving.contains($0) }
        sort = .manual
        reorder(toTop ? movedIDs + rest : rest + movedIDs)
    }

    private func reorder(_ ids: [Int64]) {
        let collections = app.collections
        Task {
            do { try await collections.reorderItems(ids) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }
}

private struct EditorRequest: Identifiable {
    let id = UUID()
    let replacingIndex: Int?
}
