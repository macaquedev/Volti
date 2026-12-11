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
    }
}

private struct SetlistsListView: View {
    let parentID: Int64?
    let title: String
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @State private var editMode: EditMode = .inactive
    @State private var query = ""
    @State private var creating: Creation?
    @State private var newName = ""
    @State private var infoSetlist: Setlist?

    private enum Creation: Identifiable {
        case setlist, folder
        var id: Self { self }
    }

    private var rows: [Setlist] {
        let siblings = library.setlists.filter { $0.parentID == parentID }
        let filtered = query.isEmpty ? siblings : siblings.filter { $0.title.localizedCaseInsensitiveContains(query) }
        switch shell.setlistsMenu.sort {
        case .manual: return filtered.sorted { $0.position < $1.position }
        case .alphabetical: return filtered.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .fresh: return filtered.sorted { lastPlayed($0) < lastPlayed($1) }
        }
    }

    private func lastPlayed(_ setlist: Setlist) -> Date {
        library.scores(in: setlist.id).compactMap(\.lastOpenedAt).max() ?? .distantPast
    }

    var body: some View {
        List {
            ForEach(rows) { setlist in
                NavigationLink(value: SetlistRoute(id: setlist.id ?? 0)) { row(setlist) }
                    .accessibilityIdentifier("menu.setlists.row.\(setlist.title)")
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { delete([setlist]) }
                    }
                    .contextMenu {
                        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(setlist) }
                            .disabled(setlist.isFolder)
                        Button("Rename", systemImage: "pencil") { infoSetlist = setlist }
                        Button("Delete", systemImage: "trash", role: .destructive) { delete([setlist]) }
                    }
            }
            .onDelete { offsets in delete(offsets.map { rows[$0] }) }
            .onMove(perform: move)
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find")
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    parentID == nil ? "No Setlists" : "Empty Folder", systemImage: "music.note.list",
                    description: Text("Tap + to create a setlist or folder."))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("New Setlist", systemImage: "music.note.list") { newName = ""; creating = .setlist }
                    Button("Add Folder", systemImage: "folder.badge.plus") { newName = ""; creating = .folder }
                } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New")
                    .accessibilityIdentifier("menu.setlists.new")
                sortMenu
                EditModeButton(editMode: $editMode)
            }
        }
        .environment(\.editMode, $editMode)
        .alert(creating == .folder ? "New Folder" : "New Setlist", isPresented: Binding(get: { creating != nil }, set: { if !$0 { creating = nil } })) {
            TextField("Title", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { create() }
        }
        .sheet(item: $infoSetlist) { SetlistInfoSheet(setlist: $0) }
    }

    private var sortMenu: some View {
        @Bindable var state = shell.setlistsMenu
        return Menu {
            Picker("Sort", selection: $state.sort) {
                ForEach(SetlistSort.allCases) { Text($0.title).tag($0) }
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityIdentifier("menu.setlists.sort")
    }

    private func row(_ setlist: Setlist) -> some View {
        let count = setlist.isFolder
            ? library.setlists.filter { $0.parentID == setlist.id }.count
            : library.items(in: setlist.id).count
        return HStack(spacing: 10) {
            Image(systemName: setlist.isFolder ? "folder" : "music.note.list")
                .foregroundStyle(Color.openScoreAccent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(setlist.title)
                Text("\(count) \(count == 1 ? "item" : "items")").font(.footnote).foregroundStyle(.secondary)
                if !setlist.isFolder {
                    Label("\(library.scores(in: setlist.id).reduce(0) { $0 + $1.pageCount }) pages", systemImage: "doc.on.doc")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button { infoSetlist = setlist } label: { Image(systemName: "info.circle").font(.title3) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Info")
                .accessibilityIdentifier("menu.setlists.info")
        }
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let creating else { return }
        let collections = app.collections
        let parent = parentID
        Task { try? await collections.createSetlist(title: name, isFolder: creating == .folder, parentID: parent) }
    }

    private func delete(_ setlists: [Setlist]) {
        let ids = setlists.compactMap(\.id)
        let collections = app.collections
        Task { try? await collections.deleteSetlists(ids: ids) }
    }

    private func duplicate(_ setlist: Setlist) {
        let collections = app.collections
        Task { try? await collections.duplicateSetlist(setlist) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard shell.setlistsMenu.sort == .manual, query.isEmpty else { return }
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
                    HStack { Text("No Library"); Spacer(); Image(systemName: "checkmark").foregroundStyle(Color.openScoreAccent) }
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
            if parentID == id { Image(systemName: "checkmark").foregroundStyle(Color.openScoreAccent) }
        }
        .contentShape(Rectangle())
        .onTapGesture { parentID = id }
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
