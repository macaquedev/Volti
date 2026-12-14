import SwiftUI

struct SetlistContentsView: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var isEditing = false
    @State private var selection = Set<Int64>()
    @State private var showingEditor = false

    private var items: [SetlistItem] { library.items(in: setlist.id) }
    private var queue: [Score] { library.scores(in: setlist.id) }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "setlist", onBack: { shell.setlistsMenu.path.removeLast() }, isEditing: $isEditing) {
                if isEditing { editActions } else { moreActions }
            }
            List {
                SidebarTitle(title: setlist.title)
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
                .onMove(perform: move)
                if items.isEmpty {
                    Text("Tap + to add scores.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.panel.secondaryText)
                        .padding(.vertical, 20)
                        .listRowSeparator(.hidden)
                        .panelListRow(insetLeading: 20)
                }
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
        }
        .overlay(alignment: .bottom) {
            SidebarBottomBar {
                GlassCircleButton(symbol: "plus", label: "Add Items", identifier: "menu.setlist.add") { showingEditor = true }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .sheet(isPresented: $showingEditor) { SetlistEditor(setlist: setlist).panelSurface() }
    }

    @ViewBuilder
    private var moreActions: some View {
        Section {
            Button("Play from Start", systemImage: "play") {
                if let first = queue.first { app.open(first, queue: queue) }
            }
            .disabled(queue.isEmpty)
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                if let first = queue.first { app.open(first, queue: queue, inNewTab: true) }
            }
            .disabled(queue.isEmpty)
            Button("Shuffle", systemImage: "shuffle") { shuffle() }
                .disabled(items.count < 2)
        }
        Section {
            Button("Add Items", systemImage: "plus") { showingEditor = true }
        }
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
            if isEditing { SelectionCircle(isSelected: isSelected) }
            VStack(alignment: .leading, spacing: 26) {
                Text(score?.title ?? item.placeholderTitle ?? "Missing score")
                    .font(.system(size: 17))
                    .italic(score == nil)
                    .foregroundStyle(titleColor(score))
                    .fixedSize(horizontal: false, vertical: true)
                if let tempo = score?.tempo {
                    HStack(spacing: 4) {
                        Image(systemName: "metronome")
                        Text("\(tempo)")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.panel.secondaryText)
                } else if score == nil {
                    Text("Placeholder").font(.system(size: 11)).foregroundStyle(Theme.panel.secondaryText)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 4)
            if !isEditing, let score {
                InfoButton(identifier: "menu.setlist.info") { shell.showMetadata(for: [score]) }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .rowAction { activate(item, score: score) }
        .accessibilityIdentifier("menu.setlist.row.\(score?.title ?? item.placeholderTitle ?? "missing")")
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove([item]) }
        }
        .contextMenu {
            if let score {
                Button("Open in New Tab", systemImage: "plus.square.on.square") {
                    app.open(score, queue: queue, inNewTab: true)
                }
                Button("Info", systemImage: "info.circle") { shell.showMetadata(for: [score]) }
            }
            Button("Move to Top", systemImage: "arrow.up.to.line") { relocate([item], toTop: true) }
            Button("Move to Bottom", systemImage: "arrow.down.to.line") { relocate([item], toTop: false) }
            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove([item]) }
        }
    }

    private func titleColor(_ score: Score?) -> Color {
        guard let score else { return Theme.panel.secondaryText }
        return score.id == tabs.active?.score.id ? Theme.panel.accent : Theme.panel.primaryText
    }

    private func activate(_ item: SetlistItem, score: Score?) {
        if isEditing {
            guard let id = item.id else { return }
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else if let score {
            app.open(score, queue: queue)
        }
    }

    private func remove(_ removed: [SetlistItem]) {
        let ids = removed.compactMap(\.id)
        selection.subtract(ids)
        let collections = app.collections
        Task { try? await collections.removeItems(ids: ids) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ids = items.compactMap(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        reorder(ids)
    }

    private func relocate(_ moved: [SetlistItem], toTop: Bool) {
        let movedIDs = moved.compactMap(\.id)
        let rest = items.compactMap(\.id).filter { !movedIDs.contains($0) }
        reorder(toTop ? movedIDs + rest : rest + movedIDs)
    }

    private func shuffle() {
        reorder(items.compactMap(\.id).shuffled())
    }

    private func reorder(_ ids: [Int64]) {
        let collections = app.collections
        Task { try? await collections.reorderItems(ids) }
    }
}
