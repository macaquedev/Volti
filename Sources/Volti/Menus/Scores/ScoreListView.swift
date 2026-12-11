import SwiftUI

struct ScoreListView: View {
    let scores: [Score]
    var fixedSort: ScoreSort?

    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<Score.ID>()
    @State private var query = ""
    @State private var derived = ScoreListDerived()
    @State private var pendingDelete: [Score] = []
    @State private var comingSoon: String?
    @State private var infoScore: Score?

    private var state: ScoresMenuState { shell.scoresMenu }
    private var sort: ScoreSort { fixedSort ?? state.sort }
    private var showsGrid: Bool { state.isGrid && !editMode.isEditing }
    private var selectedScores: [Score] { derived.visible.filter { selection.contains($0.id) } }

    var body: some View {
        Group {
            if showsGrid { grid } else { list }
        }
        .overlay { if derived.visible.isEmpty { emptyState } }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ellipsisMenu
                EditModeButton(editMode: $editMode)
            }
        }
        .environment(\.editMode, $editMode)
        .onAppear(perform: recompute)
        .onChange(of: scores) { recompute() }
        .onChange(of: query) { recompute() }
        .onChange(of: sort) { recompute() }
        .onChange(of: settings.showSectionHeaders) { recompute() }
        .onChange(of: editMode) { if !editMode.isEditing { selection = [] } }
        .confirmationDialog(
            pendingDelete.count == 1 ? "Delete \(pendingDelete[0].title)?" : "Delete \(pendingDelete.count) scores?",
            isPresented: Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }),
            titleVisibility: .visible
        ) {
            Button("Delete PDF", role: .destructive) {
                let doomed = pendingDelete
                pendingDelete = []
                selection = []
                Task { for score in doomed { await app.delete(score) } }
            }
        } message: {
            Text("The file is removed from Files as well.")
        }
        .comingSoonAlert($comingSoon)
        .sheet(item: $infoScore) { PropertiesSheet(score: $0) }
    }

    private func recompute() {
        derived = .make(scores: scores, sort: sort, query: query, groupsByLetter: settings.showSectionHeaders)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                if derived.sections.isEmpty {
                    ForEach(derived.visible) { row($0) }
                } else {
                    ForEach(derived.sections) { section in
                        Section(section.letter) {
                            ForEach(section.rows) { row($0) }
                        }
                        .id(section.letter)
                    }
                }
            }
            .listStyle(.plain)
            .overlay(alignment: .trailing) {
                if settings.showIndexStrip, !derived.sections.isEmpty {
                    AlphabetIndexStrip(letters: derived.sections.map(\.letter)) { letter in
                        proxy.scrollTo(letter, anchor: .top)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                ForEach(derived.visible) { score in
                    ScoreGridCell(score: score)
                        .onTapGesture { app.open(score, queue: derived.visible) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("menu.scores.cell.\(score.title)")
                        .contextMenu { contextMenu(for: score) }
                }
            }
            .padding(16)
        }
    }

    private func row(_ score: Score) -> some View {
        ScoreRowView(score: score) { infoScore = score }
            .modifier(OpenOnTap(isEnabled: !editMode.isEditing) { app.open(score, queue: derived.visible) })
            .accessibilityIdentifier("menu.scores.row.\(score.title)")
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [score] }
                ShareLink(item: app.store.fileURL(for: score)) { Label("Share", systemImage: "square.and.arrow.up") }
                    .tint(.blue)
            }
            .contextMenu { contextMenu(for: score) }
    }

    @ViewBuilder
    private func contextMenu(for score: Score) -> some View {
        Button("Open", systemImage: "doc") { app.open(score, queue: derived.visible) }
        Button("Open in New Tab", systemImage: "plus.square.on.square") {
            app.open(score, queue: derived.visible, inNewTab: true)
        }
        Button("Properties", systemImage: "info.circle") { infoScore = score }
        ShareLink(item: app.store.fileURL(for: score))
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = [score] }
    }

    @ViewBuilder
    private var ellipsisMenu: some View {
        Menu {
            if editMode.isEditing { editActions } else { viewActions }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityIdentifier("menu.scores.more")
    }

    @ViewBuilder
    private var viewActions: some View {
        @Bindable var state = state
        if fixedSort == nil {
            Picker("Sort", selection: $state.sort) {
                ForEach(ScoreSort.allCases) { Label($0.title, systemImage: "arrow.up.arrow.down") .tag($0) }
            }
        }
        Picker("View", selection: $state.isGrid) {
            Label("List", systemImage: "list.bullet").tag(false)
            Label("Grid", systemImage: "square.grid.2x2").tag(true)
        }
        Divider()
        Button("Import…", systemImage: "square.and.arrow.down") { shell.showingImporter = true }
    }

    @ViewBuilder
    private var editActions: some View {
        let hasSelection = !selection.isEmpty
        Button("Select All") { selection = Set(derived.visible.map(\.id)) }
        Button("Select None") { selection = [] }
        ShareLink(items: selectedScores.map { app.store.fileURL(for: $0) }) { Label("Share", systemImage: "square.and.arrow.up") }
            .disabled(!hasSelection)
        Button("Edit", systemImage: "pencil") { comingSoon = "Edit" }.disabled(!hasSelection)
        Button("Copy", systemImage: "doc.on.doc") { comingSoon = "Copy" }.disabled(!hasSelection)
        Button("Fetch", systemImage: "arrow.down.circle") { comingSoon = "Fetch" }.disabled(!hasSelection)
        Button("Merge", systemImage: "arrow.triangle.merge") { comingSoon = "Merge" }.disabled(selection.count < 2)
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = selectedScores }.disabled(!hasSelection)
    }

    private var emptyState: some View {
        ContentUnavailableView(
            query.isEmpty ? "No Scores" : "No Results",
            systemImage: "music.note.list",
            description: Text(query.isEmpty ? "Import PDFs or add them through the Files app." : "Nothing matches \"\(query)\"."))
    }
}
