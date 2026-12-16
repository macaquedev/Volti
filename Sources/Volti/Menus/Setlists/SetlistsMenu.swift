import SwiftUI

struct SetlistsMenu: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var state = shell.setlistsMenu
        NavigationStack(path: $state.path) {
            SetlistsListView(parentID: nil, title: "Setlists")
                .navigationDestination(for: SetlistRoute.self) { route in
                    if let setlist = library.setlists.first(where: { $0.id == route.id }) {
                        if setlist.isFolder {
                            SetlistsListView(parentID: route.id, title: setlist.title)
                        } else {
                            SetlistContentsView(setlist: setlist)
                        }
                    }
                }
        }
        .tint(Theme.panel.accent)
        .onChange(of: library.hasLoaded, initial: true) {
            if library.hasLoaded { state.restore(from: library.setlists) }
        }
        .onChange(of: library.setlists) { state.restore(from: library.setlists) }
    }
}

private struct SetlistsListView: View {
    let parentID: Int64?
    let title: String
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @State private var isEditing = false
    @State private var selection = Set<Int64>()
    @State private var creating: Creation?
    @State private var newName = ""
    @State private var droppedScoreIDs: [Int64] = []
    @State private var atTop = false
    @State private var query = ""
    @State private var findRevealed = false
    @State private var editingLists: EditingLists?
    @State private var sharing: Setlist?
    @State private var pendingDelete: [Setlist] = []

    private struct EditingLists: Identifiable {
        let lists: [Setlist]
        var id: [Int64] { lists.compactMap(\.id) }
    }

    private var reorderable: Bool { shell.setlistsMenu.sort == .manual && query.isEmpty }

    private enum Creation: Identifiable {
        case setlist, folder
        var id: Self { self }
    }

    private var rows: [Setlist] {
        let siblings = library.setlists.filter { $0.parentID == parentID && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        switch shell.setlistsMenu.sort {
        case .manual: return siblings.sorted { $0.position < $1.position }
        case .alphabetical: return siblings.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .fresh: return siblings.sorted { lastPlayed($0) < lastPlayed($1) }
        }
    }

    private func lastPlayed(_ setlist: Setlist) -> Date {
        library.scores(in: setlist.id).compactMap(\.lastOpenedAt).max() ?? .distantPast
    }

    var body: some View {
        VStack(spacing: 0) {
            SidebarTopBar(
                identifier: "setlists",
                onBack: parentID == nil ? nil : { shell.setlistsMenu.path.removeLast() },
                isEditing: $isEditing
            ) {
                if isEditing { editActions } else { sortActions }
            }
            List {
                SidebarTitle(title: title)
                    .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                if findRevealed || !query.isEmpty {
                    FindField(text: $query, identifier: "menu.setlists.find")
                        .listRowSeparator(.hidden).panelListRow(insetLeading: 20).padding(.trailing, 20)
                }
                ForEach(rows) { setlist in
                    row(setlist)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                }
                .onMove(perform: reorderable ? { move(from: $0, to: $1) } : nil)
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
                    .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
            }
            .darkPanelList()
            .revealsFindOnPull($findRevealed)
            .environment(\.editMode, Binding<EditMode>.constant(isEditing && reorderable ? .active : .inactive))
        }
        .overlay(alignment: .bottom) {
            SidebarBottomBar {
                Menu {
                    Button("New Setlist", systemImage: "music.note.list") { newName = ""; creating = .setlist }
                    Button("New Folder", systemImage: "folder.badge.plus") { newName = ""; creating = .folder }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 21))
                        .foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 50, height: 50)
                        .glassCircle()
                }
                .accessibilityLabel("New Setlist")
                .accessibilityIdentifier("menu.setlists.new")
                .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .sheet(item: $creating, onDismiss: { droppedScoreIDs = [] }) { kind in
            NavigationStack {
                Form {
                    HStack {
                        TextField(kind == .folder ? "My Folder" : "My Setlist", text: $newName)
                        Button(atTop ? "Insert at Top" : "Insert at Bottom",
                               systemImage: atTop ? "arrow.up.to.line" : "arrow.down.to.line") { atTop.toggle() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                .navigationTitle(kind == .folder ? "New Folder" : "New Setlist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { creating = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Create") { create() }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.height(180)])
        }
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete \(pendingDelete[0].title)?" : "Delete \(pendingDelete.count) setlists?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { delete(pendingDelete) }
        } message: {
            Text("The scores stay in your library.")
        }
        .sheet(item: $editingLists) { request in
            SetlistInfoSheet(lists: request.lists) { isEditing = false }
        }
        .sheet(item: $sharing) { SetlistShareSheet(setlist: $0) }
    }

    @ViewBuilder
    private var sortActions: some View {
        @Bindable var state = shell.setlistsMenu
        Section("Sorting") {
            Picker("Sorting", selection: $state.sort) {
                ForEach(SetlistSort.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        }
        Section {
            Button("New Folder", systemImage: "folder.badge.plus") { newName = ""; creating = .folder }
        }
    }

    @ViewBuilder
    private var editActions: some View {
        let chosen = rows.filter { $0.id.map(selection.contains) ?? false }
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection = Set(rows.compactMap(\.id)) }
            Button("Select None", systemImage: "circle") { selection = [] }
        }
        Section {
            if chosen.count == 1, let list = chosen.first, !list.isFolder {
                singleActions(list)
            }
            Button("Edit", systemImage: "info.circle") { editingLists = EditingLists(lists: chosen) }
                .disabled(chosen.isEmpty || (chosen.count > 1 && chosen.contains(where: \.isFolder)))
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = chosen }
                .disabled(chosen.isEmpty)
        }
    }

    private func row(_ setlist: Setlist) -> some View {
        let count = setlist.isFolder
            ? library.setlists.filter { $0.parentID == setlist.id }.count
            : library.items(in: setlist.id).count
        let isSelected = setlist.id.map(selection.contains) ?? false
        return HStack(spacing: 14) {
            Button { activate(setlist) } label: {
                HStack(spacing: 14) {
                    if isEditing { SelectionCircle(isSelected: isSelected) }
                    Image(systemName: setlist.isFolder ? "folder" : "music.note.list")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.panel.accent)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(setlist.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                        Text(count == 1 ? "1 Item" : "\(count) Items")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.panel.secondaryText)
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.setlists.row.\(setlist.title)")
            if !isEditing {
                InfoButton(identifier: "menu.setlists.info") { editingLists = EditingLists(lists: [setlist]) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.tertiaryText)
            }
        }
        .dropDestination(for: ScoreTransfer.self) { items, _ in
            guard !setlist.isFolder, let id = setlist.id else { return false }
            return receive(items, in: id)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [setlist] }
        }
        .contextMenu {
            if !setlist.isFolder { singleActions(setlist) }
            Button("Info", systemImage: "info.circle") { editingLists = EditingLists(lists: [setlist]) }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [setlist] }
        }
    }

    @ViewBuilder
    private func singleActions(_ setlist: Setlist) -> some View {
        Button("Duplicate", systemImage: "plus.square.on.square") {
            Task {
                do { try await app.collections.duplicateSetlist(setlist) }
                catch { app.errorMessage = error.localizedDescription }
            }
        }
        Button("Share", systemImage: "square.and.arrow.up") { sharing = setlist }
    }

    private func activate(_ setlist: Setlist) {
        guard let id = setlist.id else { return }
        if isEditing {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            return
        }
        shell.setlistsMenu.path.append(SetlistRoute(id: id))
    }

    private func receive(_ transfers: [ScoreTransfer], in target: Int64? = nil) -> Bool {
        let ids = transfers.compactMap { $0.resolve(in: app)?.id }
        guard !ids.isEmpty, ids.count == transfers.count else { return false }
        if let target {
            Task {
                do { try await app.collections.append(scoreIDs: ids, to: target) }
                catch { app.errorMessage = error.localizedDescription }
            }
        } else {
            droppedScoreIDs = ids
            newName = ""
            creating = .setlist
        }
        return true
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let creating else { return }
        let collections = app.collections
        let parent = parentID
        let isFolder = creating == .folder
        let scores = droppedScoreIDs
        self.creating = nil
        Task {
            do {
                let made = try await collections.createSetlist(title: name, isFolder: isFolder, parentID: parent, atTop: atTop, scoreIDs: scores)
                if !isFolder, let id = made.id { shell.setlistsMenu.path.append(SetlistRoute(id: id)) }
            } catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func delete(_ setlists: [Setlist]) {
        let ids = setlists.compactMap(\.id)
        pendingDelete = []
        selection = []
        let collections = app.collections
        Task { try? await collections.deleteSetlists(ids: ids) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard reorderable else { return }
        var ids = rows.compactMap(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        let collections = app.collections
        Task { try? await collections.reorderSetlists(ids) }
    }
}

struct SetlistInfoSheet: View {
    let lists: [Setlist]
    let onSave: () -> Void
    @State private var newFolder = ""
    @State private var name: String
    @State private var parentID: Int64?
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    init(lists: [Setlist], onSave: @escaping () -> Void) {
        self.lists = lists
        self.onSave = onSave
        _name = State(initialValue: lists.first?.title ?? "")
        _parentID = State(initialValue: lists.first?.parentID)
    }

    private var folderName: String { newFolder.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if lists.count == 1 { Section("Name") { TextField("Name", text: $name) } }
                if lists.first?.isFolder == false {
                    Section("Folder") {
                        folderRow("No Folder", id: nil)
                        ForEach(library.setlists.filter(\.isFolder)) { folderRow($0.title, id: $0.id) }
                        TextField("New Folder", text: $newFolder)
                    }
                }
            }
            .navigationTitle(lists.count == 1 ? name : "\(lists.count) Setlists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", systemImage: "checkmark.circle.fill") { save() }.labelStyle(.iconOnly)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func folderRow(_ title: String, id: Int64?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if folderName.isEmpty && parentID == id { Image(systemName: "checkmark").foregroundStyle(Theme.chrome.accent) }
        }
        .contentShape(Rectangle())
        .rowAction { newFolder = ""; parentID = id }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await app.collections.editSetlists(lists.compactMap(\.id), title: title, parentID: parentID,
                                                      newFolder: folderName.isEmpty ? nil : folderName)
                onSave()
                dismiss()
            } catch { app.errorMessage = error.localizedDescription }
        }
    }
}
