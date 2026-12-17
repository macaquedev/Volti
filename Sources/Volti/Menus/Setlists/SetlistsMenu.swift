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
    @State private var selection = Set<Setlist>()
    @State private var creating: SetlistCreation?
    @State private var query = ""
    @State private var findRevealed = false
    @State private var editingLists: EditingLists?
    @State private var renaming: Setlist?
    @State private var pendingDelete: Deletion?

    private struct Deletion {
        let lists: [Setlist]
        let activeID: Int64?

        var title: String {
            lists.count == 1 ? "Delete \(lists[0].title)?" : "Delete \(lists.count) setlists?"
        }
    }

    private struct EditingLists: Identifiable {
        let lists: [Setlist]
        var id: [Int64] { lists.compactMap(\.id) }
    }

    private var reorderable: Bool { shell.setlistsMenu.sort == .manual && query.isEmpty }

    private var rows: [Setlist] {
        library.setlists(in: parentID, sort: shell.setlistsMenu.sort, matching: query)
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
                SidebarTitle(title: title, subtitle: parentID == nil ? library.activeLibrary?.title : nil)
                    .id(FindAnchor.top)
                    .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
                    .padding(.top, 5)
                    .padding(.bottom, 8)
                    .listRowSeparator(.hidden)
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                if findRevealed || !query.isEmpty {
                    FindField(text: $query, identifier: "menu.setlists.find")
                        .listRowSeparator(.hidden).panelListRow(insetLeading: 20).padding(.trailing, 20)
                }
                let displayed = rows
                ForEach(displayed) { setlist in
                    row(setlist)
                        .moveDisabled(setlist.parentID != parentID)
                        .panelListRow(insetLeading: 20)
                        .padding(.trailing, 20)
                }
                .onMove(perform: reorderable ? { move(displayed, from: $0, to: $1) } : nil)
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
                    .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
            }
            .darkPanelList()
            .revealsFindOnPull($findRevealed)
            .menuFind(.setlists(parentID), reveal: $findRevealed)
            .environment(\.editMode, Binding<EditMode>.constant(isEditing && reorderable ? .active : .inactive))
        }
        .overlay(alignment: .bottom) {
            SidebarBottomBar { height in
                SetlistCreateMenu(request: $creating, size: height)
                    .accessibilityIdentifier("menu.setlists.new")
                    .dropDestination(for: ScoreTransfer.self) { items, _ in receive(items) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: isEditing) { if !isEditing { selection = [] } }
        .onChange(of: library.membership.activeID) { selection = [] }
        .background {
            renamePrompt
            SetlistCreationPrompt(request: $creating, parentID: parentID) { list in
                if !list.isFolder, let id = list.id { shell.setlistsMenu.path.append(SetlistRoute(id: id)) }
            }
        }
        .confirmationDialog(
            pendingDelete?.title ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible, presenting: pendingDelete
        ) { request in
            Button("Delete", role: .destructive) { delete(request) }
        } message: { request in
            if request.lists.contains(where: \.isFolder) {
                Text("This also deletes any setlists inside the selected folders. The scores stay in your library.")
            } else {
                Text("The scores stay in your library.")
            }
        }
        .fullScreenCover(item: $editingLists) { request in
            SetlistInfoSheet(lists: request.lists, membership: library.membership) { isEditing = false }
                .panelOverlay()
        }
    }

    private var renamePrompt: some View {
        // PanelPrompt clears its presentation binding before invoking submit.
        let target = renaming
        return PanelPrompt(isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                           title: "Rename", initialValue: target?.title ?? "", action: "Rename",
                           isValid: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { title in
            guard let target else { return }
            Task {
                do { try await app.collections.renameSetlist(target, to: title) }
                catch { app.errorMessage = error.localizedDescription }
            }
        }
        .frame(width: 0, height: 0)
    }

    @ViewBuilder
    private var sortActions: some View {
        SetlistSortPicker()
        Section {
            Button("New Folder", systemImage: "folder.badge.plus") { creating = SetlistCreation(isFolder: true) }
        }
    }

    @ViewBuilder
    private var editActions: some View {
        let chosen = rows.filter(selection.contains)
        let activeID = library.membership.activeID
        let deletion = Deletion(lists: chosen, activeID: activeID)
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection = Set(rows) }
            Button("Select None", systemImage: "circle") { selection = [] }
        }
        Section {
            if chosen.count == 1, let list = chosen.first, !list.isFolder {
                duplicateButton(list, activeID: activeID)
                shareButton(list)
            }
            Button("Edit", systemImage: "info.circle") { editingLists = EditingLists(lists: chosen) }
                .disabled(chosen.isEmpty || (chosen.count > 1 && chosen.contains(where: \.isFolder)))
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = deletion }
                .disabled(chosen.isEmpty)
        }
    }

    private func row(_ setlist: Setlist) -> some View {
        let isSelected = selection.contains(setlist)
        let activeID = library.membership.activeID
        return HStack(spacing: 1) {
            Button { activate(setlist) } label: {
                SetlistRowLabel(setlist: setlist, selected: isEditing ? isSelected : nil)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.setlists.row.\(setlist.title)")
            if !isEditing {
                InfoButton(identifier: "menu.setlists.info") { editingLists = EditingLists(lists: [setlist]) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.panel.inactiveGlyph)
                    .frame(width: 12)
            }
        }
        .dropDestination(for: ScoreTransfer.self) { items, _ in
            guard !setlist.isFolder, setlist.id != nil else { return false }
            return receive(items, in: library.membership.destination(for: setlist))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            DeleteSwipeButton { deleteSingle(setlist, activeID: activeID) }
            Button("Rename", systemImage: "character.cursor.ibeam") { renaming = setlist }
                .tint(Theme.panel.removeAction)
            if !setlist.isFolder {
                shareButton(setlist)
                    .tint(Theme.panel.shareAction)
            }
        }
        .contextMenu {
            if !isEditing { contextActions(setlist, activeID: activeID) }
        }
    }

    @ViewBuilder
    private func contextActions(_ list: Setlist, activeID: Int64?) -> some View {
        if !list.isFolder { shareButton(list) }
        Button("Edit", systemImage: "info.circle") { editingLists = EditingLists(lists: [list]) }
        if !list.isFolder {
            Button("Copy", systemImage: "doc.on.doc") {
                shell.setlistsMenu.copiedSetlist = .init(title: list.title, items: library.items(in: list.id))
            }
            if let copy = shell.setlistsMenu.copiedSetlist {
                Button("Paste", systemImage: "doc.on.clipboard") { duplicate(list, from: copy, activeID: activeID) }
            }
        }
        Button("Rename", systemImage: "character.cursor.ibeam") { renaming = list }
        if !list.isFolder { duplicateButton(list, activeID: activeID) }
        if list.parentID == parentID {
            Menu("Move", systemImage: "arrow.up.arrow.down") {
                Button("To Top", systemImage: "arrow.up") { relocate(list, toTop: true) }
                Button("To Bottom", systemImage: "arrow.down") { relocate(list, toTop: false) }
            }
        }
        Divider()
        PanelDeleteMenu { deleteSingle(list, activeID: activeID) }
    }

    private func duplicateButton(_ list: Setlist, activeID: Int64?) -> some View {
        Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(list, activeID: activeID) }
    }

    private func duplicate(_ target: Setlist, from copy: CollectionsStore.SetlistCopy? = nil, activeID: Int64?) {
        Task {
            do { try await app.collections.duplicateSetlist(target, from: copy, activeID: activeID) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func shareButton(_ setlist: Setlist) -> some View {
        ScoreShareButton(source: .setlist(setlist))
    }

    private func activate(_ setlist: Setlist) {
        guard let id = setlist.id else { return }
        if isEditing {
            if selection.contains(setlist) { selection.remove(setlist) } else { selection.insert(setlist) }
            return
        }
        shell.setlistsMenu.path.append(SetlistRoute(id: id))
    }

    private func receive(_ transfers: [ScoreTransfer], in target: SetlistDestination? = nil) -> Bool {
        let ids = transfers.compactMap { $0.resolve(in: app)?.id }
        guard !ids.isEmpty, ids.count == transfers.count else { return false }
        if let target {
            Task {
                do { try await app.collections.append(scoreIDs: ids, to: target) }
                catch { app.errorMessage = error.localizedDescription }
            }
        } else {
            creating = SetlistCreation(scoreIDs: ids)
        }
        return true
    }

    private func deleteSingle(_ list: Setlist, activeID: Int64?) {
        Task {
            do {
                let deleted = try await app.collections.deleteSingle(list, activeID: activeID)
                if !deleted { pendingDelete = Deletion(lists: [list], activeID: activeID) }
            } catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func delete(_ request: Deletion) {
        Task {
            do {
                try await app.collections.deleteSetlists(request.lists, activeID: request.activeID)
                selection.subtract(request.lists)
            } catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func move(_ displayed: [Setlist], from source: IndexSet, to destination: Int) {
        // Some root rows may be children of folders hidden in this library.
        // They remain navigable, but cannot move with their apparent siblings.
        guard reorderable, (0...displayed.count).contains(destination),
              source.allSatisfy({ displayed.indices.contains($0) && displayed[$0].parentID == parentID }) else { return }
        var moved = displayed
        moved.move(fromOffsets: source, toOffset: destination)
        reorder(displayed, to: moved)
    }

    private func relocate(_ list: Setlist, toTop: Bool) {
        let original = library.setlists(in: parentID, sort: .manual)
        guard list.parentID == parentID, original.contains(list) else { return }
        let rest = original.filter { $0.id != list.id }
        shell.setlistsMenu.sort = .manual
        reorder(original, to: toTop ? [list] + rest : rest + [list])
    }

    private func reorder(_ original: [Setlist], to ordered: [Setlist]) {
        let visible = original.filter { $0.parentID == parentID }
        let target = ordered.filter { $0.parentID == parentID }.compactMap(\.id)
        let ids = visible.compactMap(\.id)
        guard ids != target, ids.count == visible.count,
              visible == library.setlists.filter({ $0.parentID == parentID }) else { return }
        let siblings = library.allSetlists.filter { $0.parentID == parentID }
        let activeID = library.membership.activeID
        Task {
            do {
                try await app.collections.reorderSetlists(in: parentID, replacing: ids,
                                                          with: target, siblings: siblings, activeID: activeID)
            } catch { app.errorMessage = error.localizedDescription }
        }
    }
}

/// Freeze the assignment snapshot while Info is open. A mixed batch has no
/// selected row until the user explicitly chooses one, including No Library.
private struct SetlistLibraryDraft {
    let snapshot: LibrarySnapshot
    private let original: Set<Int64?>
    private var confirmed = false
    private(set) var change: SetlistLibraryChange?
    var pending: Int64?

    init(lists: [Setlist], snapshot: LibrarySnapshot) {
        self.snapshot = snapshot
        original = Set(lists.map { snapshot.libraryID(forSetlist: $0.id) })
    }

    func isSelected(_ id: Int64?) -> Bool {
        if let change { return change.libraryID == id }
        return original == [id]
    }

    mutating func select(_ id: Int64?, containsItems: Bool = true) {
        guard !isSelected(id) else { return }
        if let id, containsItems, !confirmed, original != [id] {
            pending = id
        } else {
            change = original == [id] ? nil : SetlistLibraryChange(original: snapshot, libraryID: id)
        }
    }

    mutating func confirm(_ id: Int64) {
        confirmed = true
        select(id)
    }
}

struct SetlistInfoSheet: View {
    let lists: [Setlist]
    let onSave: () -> Void
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var creating: SetlistCreation?
    @State private var name: String
    @State private var parentID: Int64?
    @State private var assignment: SetlistLibraryDraft
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    init(lists: [Setlist], membership: LibrarySnapshot, onSave: @escaping () -> Void) {
        self.lists = lists
        self.onSave = onSave
        _name = State(initialValue: lists.first?.title ?? "")
        _parentID = State(initialValue: lists.first?.parentID)
        _assignment = State(initialValue: SetlistLibraryDraft(lists: lists, snapshot: membership))
    }

    private var hasChanges: Bool {
        name != lists.first?.title || parentID != lists.first?.parentID || assignment.change != nil
    }

    var body: some View {
        CenteredCard(width: 420, height: 973) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    CircleIconButton(symbol: "xmark", label: "Cancel", fill: Theme.panel.ink.opacity(0.12)) {
                        if hasChanges { confirmDiscard = true }
                        else { dismiss() }
                    }
                    .accessibilityIdentifier("menu.setlists.info.cancel")
                    .background {
                        PanelPrompt(isPresented: $confirmDiscard, title: "Are you sure?", action: "Do Not Save",
                                    destructive: true, style: .actionSheet) { _ in dismiss() }
                    }
                    Text(lists.count == 1 ? name : "\(lists.count) Setlists")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.panel.primaryText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                    FilledCheckButton(label: "Save", action: save)
                        .accessibilityIdentifier("menu.setlists.info.save")
                }
                .padding(.horizontal, 10)
                .frame(height: 64)
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if lists.count == 1 {
                            SettingsGroup(header: "Name") { nameField }
                        }
                        if lists.first?.isFolder == false {
                            SettingsGroup(header: "Folder", tint: Theme.panel.accent) {
                                folderRow("No Folder", id: nil)
                                ForEach(library.setlists.filter(\.isFolder)) { folderRow($0.title, id: $0.id) }
                                SettingsButtonRow(title: "New Folder…", symbol: "folder.badge.plus") {
                                    creating = SetlistCreation(isFolder: true)
                                }
                            }
                            if !assignment.snapshot.libraries.isEmpty {
                                SettingsGroup(header: "Library", tint: Theme.panel.accent) {
                                    libraryRow("No Library", id: nil)
                                    ForEach(assignment.snapshot.libraries) { libraryRow($0.title, id: $0.id) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
            .disabled(saving)
        }
        .ignoresSafeArea(.container, edges: .vertical)
        .background(Theme.panel.scrim.ignoresSafeArea())
        .background {
            libraryPrompt
            // A new folder exists immediately, even if the move is later discarded.
            SetlistCreationPrompt(request: $creating, parentID: nil, showsPlacement: false, failure: $saveError) {
                parentID = $0.id
            }
        }
        .alert("Could Not Save Setlist", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(saveError ?? "") }
    }

    private var nameField: some View {
        HStack {
            TextField("Name", text: $name)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.accent)
                .autocorrectionDisabled()
                .accessibilityIdentifier("menu.setlists.info.name")
            if !name.isEmpty {
                Button { name = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.ink.opacity(0.2))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Name")
            }
        }
        .modifier(SettingsRowFrame(hasIcon: false))
    }

    private func folderRow(_ title: String, id: Int64?) -> some View {
        Button { parentID = id } label: {
            HStack {
                SettingsLabel(title: title, symbol: id == nil ? nil : "folder")
                Spacer()
                if parentID == id { Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent) }
            }
            .modifier(SettingsRowFrame(hasIcon: id != nil))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(parentID == id ? .isSelected : [])
    }

    private func libraryRow(_ title: String, id: Int64?) -> some View {
        SettingsCheckRow(title: title, isOn: Binding(
            get: { assignment.isSelected(id) },
            set: { checked in
                if checked {
                    assignment.select(id, containsItems: lists.contains { !library.unsortedItems(in: $0.id).isEmpty })
                }
            }
        ))
        .accessibilityIdentifier("menu.setlists.info.library.\(id.map(String.init) ?? "none")")
    }

    private var libraryPrompt: some View {
        // PanelPrompt clears the binding before invoking the selected action.
        let pending = assignment.pending
        return PanelPrompt(isPresented: Binding(
            get: { assignment.pending != nil }, set: { if !$0 { assignment.pending = nil } }
        ), title: "Library Change",
           message: "All of the items in this setlist will also be added to the selected library. Do you want to continue?",
           action: "Continue") { _ in
            if let pending { assignment.confirm(pending) }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { saving = false }
            do {
                try await app.collections.editSetlists(lists, title: title, parentID: parentID,
                                                       libraryChange: assignment.change)
                onSave()
                dismiss()
            } catch { saveError = error.localizedDescription }
        }
    }
}
