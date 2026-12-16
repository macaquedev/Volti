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
    @State private var infoSetlist: Setlist?
    @State private var pendingDelete: [Setlist] = []

    private enum Creation: Identifiable {
        case setlist, folder
        var id: Self { self }
    }

    private var rows: [Setlist] {
        let siblings = library.setlists.filter { $0.parentID == parentID }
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
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                ForEach(rows) { setlist in
                    row(setlist)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                }
                .onMove(perform: move)
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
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
                } primaryAction: {
                    newName = ""
                    creating = .setlist
                }
                .accessibilityLabel("New Setlist")
                .accessibilityIdentifier("menu.setlists.new")
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .alert(creating == .folder ? "Name this folder:" : "Name this setlist:", isPresented: Binding(get: { creating != nil }, set: { if !$0 { creating = nil } })) {
            TextField(creating == .folder ? "My Folder" : "My Setlist", text: $newName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Create") { create() }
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
        .sheet(item: $infoSetlist) { SetlistInfoSheet(setlist: $0) }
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
            Button("Duplicate", systemImage: "plus.square.on.square") {
                let collections = app.collections
                Task { for setlist in chosen where !setlist.isFolder { try? await collections.duplicateSetlist(setlist) } }
            }
            .disabled(chosen.isEmpty)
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
            if !isEditing {
                InfoButton(identifier: "menu.setlists.info") { infoSetlist = setlist }
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.tertiaryText)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .rowAction { activate(setlist) }
        .accessibilityIdentifier("menu.setlists.row.\(setlist.title)")
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [setlist] }
        }
        .contextMenu {
            Button("Duplicate", systemImage: "plus.square.on.square") {
                let collections = app.collections
                Task { try? await collections.duplicateSetlist(setlist) }
            }
            .disabled(setlist.isFolder)
            Button("Info", systemImage: "info.circle") { infoSetlist = setlist }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [setlist] }
        }
    }

    private func activate(_ setlist: Setlist) {
        guard let id = setlist.id else { return }
        if isEditing {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            return
        }
        shell.setlistsMenu.path.append(SetlistRoute(id: id))
        let queue = library.scores(in: id)
        if !setlist.isFolder, let first = queue.first {
            app.tabs.open(first, queue: queue)
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let creating else { return }
        let collections = app.collections
        let parent = parentID
        let isFolder = creating == .folder
        Task {
            guard let made = try? await collections.createSetlist(title: name, isFolder: isFolder, parentID: parent) else { return }
            if !isFolder, let id = made.id { shell.setlistsMenu.path.append(SetlistRoute(id: id)) }
        }
    }

    private func delete(_ setlists: [Setlist]) {
        let ids = setlists.compactMap(\.id)
        pendingDelete = []
        selection = []
        if let last = UserDefaults.standard.object(forKey: SetlistsMenuState.lastViewedKey) as? Int64, ids.contains(last) {
            SetlistsMenuState.remember(nil)
        }
        let collections = app.collections
        Task { try? await collections.deleteSetlists(ids: ids) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard shell.setlistsMenu.sort == .manual else { return }
        var ids = rows.compactMap(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        let collections = app.collections
        Task { try? await collections.reorderSetlists(ids) }
    }
}

struct SetlistInfoSheet: View {
    let setlist: Setlist
    @State private var name: String
    @State private var parentID: Int64?
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    init(setlist: Setlist) {
        self.setlist = setlist
        _name = State(initialValue: setlist.title)
        _parentID = State(initialValue: setlist.parentID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name) }
                Section("Folder") {
                    folderRow("No Folder", id: nil)
                    ForEach(library.setlists.filter { $0.isFolder && $0.id != setlist.id }) { folderRow($0.title, id: $0.id) }
                }
                Section("Library") {
                    HStack { Text("No Library"); Spacer(); Image(systemName: "checkmark").foregroundStyle(Theme.chrome.accent) }
                }
            }
            .navigationTitle(setlist.title)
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
            if parentID == id { Image(systemName: "checkmark").foregroundStyle(Theme.chrome.accent) }
        }
        .contentShape(Rectangle())
        .rowAction { parentID = id }
    }

    private func save() {
        var updated = setlist
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.title = trimmed.isEmpty ? setlist.title : trimmed
        updated.parentID = parentID
        let collections = app.collections
        Task { try? await collections.updateSetlist(updated) }
        dismiss()
    }
}
