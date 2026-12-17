import SwiftUI

struct LibrariesPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @AppStorage(LibrarySnapshot.titleOrderKey) private var sortByTitle = false
    @State private var isEditing = false
    @State private var selection = Set<Int64>()
    @State private var query = ""
    @State private var findRevealed = false
    @State private var creating = false
    @State private var renaming: ScoreLibrary?
    @State private var saving = false

    private var reorderable: Bool { isEditing && !sortByTitle && query.isEmpty }

    var body: some View {
        let rows = library.orderedLibraries.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SidebarTopBar(identifier: "libraries", isEditing: $isEditing) {
                    if isEditing { editActions(rows) } else { LibrarySortOptions() }
                }
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.selectedRow) {
                    shell.dismissPanel()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("menu.libraries.close")
            }
            .padding(.trailing, 10)
            .frame(height: 64)
            List {
                VStack(spacing: 0) {
                    SidebarTitle(title: "Libraries").frame(height: 52)
                    if findRevealed || !query.isEmpty {
                        FindField(text: $query, identifier: "menu.libraries.find")
                            .padding(.bottom, 10)
                    }
                }
                .padding(.bottom, sortByTitle && query.isEmpty ? 40 : 0)
                .id(FindAnchor.top)
                .padding(.trailing, 16)
                .listRowSeparator(.hidden)
                .panelListRow(insetLeading: 16)
                if query.isEmpty { row(nil) }
                if sortByTitle {
                    let groups = Dictionary(grouping: rows) { SortKey.sectionLetter($0.title, ignoreArticles: false) }
                    ForEach(groups.keys.sorted(), id: \.self) { letter in
                        Section {
                            ForEach(groups[letter] ?? []) { libraryRow($0) }
                        } header: {
                            PanelSectionHeader(title: letter, size: 17)
                                .frame(height: 40)
                                .padding(.top, query.isEmpty ? 14 : 0)
                                .panelSectionHeader(leading: 16, background: Theme.panel.card)
                        }
                    }
                } else {
                    ForEach(rows) { libraryRow($0) }
                        .onMove(perform: reorderable ? { move(rows, from: $0, to: $1) } : nil)
                }
            }
            .darkPanelList()
            .contentMargins(.bottom, 64, for: .scrollContent)
            .revealsFindOnPull($findRevealed)
            .menuFind(.libraries, reveal: $findRevealed)
            .environment(\.editMode, Binding<EditMode>.constant(reorderable ? .active : .inactive))
        }
        .overlay(alignment: .bottom) {
            GlassCircleButton(symbol: "plus", label: "New Library", identifier: "menu.libraries.new", size: 44) {
                creating = true
            }
            .padding(.bottom, 10)
        }
        .disabled(saving)
        .onChange(of: isEditing) { selection.removeAll() }
        .onChange(of: query) { selection.removeAll() }
        .background { namePrompt }
    }

    @ViewBuilder
    private func editActions(_ rows: [ScoreLibrary]) -> some View {
        let chosen = rows.filter { selection.contains($0.id) }
        Section {
            Button("Select All", systemImage: "checkmark.circle") { selection = Set(rows.map(\.id)) }
                .disabled(chosen.count == rows.count)
            Button("Select None", systemImage: "circle") { selection.removeAll() }
                .disabled(chosen.isEmpty)
        }
        if !chosen.isEmpty {
            Section {
                shareButton(chosen)
                if chosen.count == 1, let item = chosen.first { renameButton(item) }
            }
            Section {
                PanelDeleteMenu { delete(chosen) }
                    .disabled(Restrictions.preventsDeleting)
            }
        }
    }

    @ViewBuilder
    private func shareButton(_ items: [ScoreLibrary]) -> some View {
        let ids = items.reduce(into: Set<Int64>()) { ids, item in
            ids.formUnion(library.membership.scores[item.id] ?? [])
        }
        let scores = library.allScores.filter { $0.id.map(ids.contains) ?? false }
        if scores.count == 1, let score = scores.first {
            ScoreShareButton(score: score)
        } else {
            OriginalPDFShareLink(scores: SortKey.ordered(scores, ignoreArticles: library.ignoreArticles),
                                 store: app.store)
        }
    }

    private func renameButton(_ item: ScoreLibrary) -> some View {
        Button("Rename", systemImage: "character.cursor.ibeam") { renaming = item }
    }

    private func libraryRow(_ item: ScoreLibrary) -> some View {
        row(item)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !isEditing {
                    DeleteSwipeButton { delete([item]) }
                    .disabled(Restrictions.preventsDeleting)
                    renameButton(item).tint(Theme.panel.removeAction)
                    shareButton([item]).tint(Theme.panel.shareAction)
                }
            }
    }

    private func row(_ item: ScoreLibrary?) -> some View {
        let selected = item.map { selection.contains($0.id) } ?? false
        let active = library.membership.activeID == item?.id
        let details = ScoreRowDetails(setlistCount: library.itemCount(in: item), visible: [])
        return Button {
            if isEditing, let item {
                if !selection.insert(item.id).inserted { selection.remove(item.id) }
            } else if !isEditing && !active {
                perform { try await app.store.selectLibrary(item) }
            }
        } label: {
            HStack(spacing: 16) {
                if isEditing && item != nil {
                    SelectionCircle(isSelected: selected).padding(.trailing, -6)
                }
                Image(systemName: item == nil ? "books.vertical" : "book.closed")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item?.title ?? "All Libraries")
                        .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Text(details.subtitle)
                        .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 4)
                if active {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.panel.accent)
                        .frame(width: 24)
                }
                // Title order keeps its grips visible, without changing manual positions.
                if isEditing && sortByTitle && item != nil {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(Theme.panel.inactiveGlyph)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 6)
            .padding(.trailing, 16)
            .frame(minHeight: details.minimumHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits((isEditing ? selected : active) ? .isSelected : [])
        .accessibilityIdentifier("menu.libraries.row.\(item?.title ?? "all")")
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 16 }
        .panelListRow(insetLeading: 16, selected: isEditing && selected)
    }

    private var namePrompt: some View {
        let item = renaming
        let fallback = "My Library"
        return PanelPrompt(isPresented: Binding(get: { creating || renaming != nil }, set: {
            if !$0 { creating = false; renaming = nil }
        }), title: item == nil ? "Name this library:" : "Rename Library:",
           initialValue: item?.title ?? "", action: item == nil ? "Create" : "Rename",
           configureField: { $0.placeholder = fallback }) { input in
            let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = name.isEmpty ? fallback : name
            perform {
                if let item {
                    try await app.store.renameLibrary(item, to: title)
                    selection.remove(item.id)
                } else {
                    _ = try await app.store.createLibrary(title: title)
                }
            }
        }
        .frame(width: 0, height: 0)
    }

    private func move(_ rows: [ScoreLibrary], from source: IndexSet, to destination: Int) {
        guard reorderable else { return }
        var ordered = rows
        ordered.move(fromOffsets: source, toOffset: destination)
        if ordered != rows { perform { try await app.store.reorderLibraries(ordered) } }
    }

    private func delete(_ items: [ScoreLibrary]) {
        guard !Restrictions.preventsDeleting else { return }
        perform {
            try await app.store.deleteLibraries(items)
            selection.subtract(items.map(\.id))
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await action() }
            catch { app.errorMessage = error.localizedDescription }
        }
    }
}
