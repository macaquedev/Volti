import SwiftUI

struct SetlistContentsView: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @State private var editMode: EditMode = .inactive
    @State private var showingEditor = false

    private var items: [SetlistItem] { library.items(in: setlist.id) }
    private var queue: [Score] { library.scores(in: setlist.id) }

    var body: some View {
        List {
            ForEach(items) { item in row(item) }
                .onMove(perform: move)
        }
        .listStyle(.plain)
        .navigationTitle(setlist.title)
        .navigationBarTitleDisplayMode(.large)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("Empty Setlist", systemImage: "music.note.list", description: Text("Tap + to add scores."))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Add Scores", systemImage: "plus") { showingEditor = true }
                Menu {
                    Button("Open in New Tab", systemImage: "plus.square.on.square") {
                        if let first = queue.first { app.open(first, queue: queue, inNewTab: true) }
                    }
                    .disabled(queue.isEmpty)
                } label: { Image(systemName: "ellipsis.circle") }
                EditModeButton(editMode: $editMode)
            }
        }
        .environment(\.editMode, $editMode)
        .sheet(isPresented: $showingEditor) { SetlistEditor(setlist: setlist) }
    }

    @ViewBuilder
    private func row(_ item: SetlistItem) -> some View {
        let score = library.score(id: item.scoreID)
        VStack(alignment: .leading, spacing: 2) {
            Text(score?.title ?? item.placeholderTitle ?? "Missing score")
                .italic(score == nil)
                .lineLimit(2)
            if let composer = score?.composer, !composer.isEmpty {
                Text(composer).font(.footnote).foregroundStyle(.secondary)
            } else if score == nil {
                Text("Placeholder").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(OpenOnTap(isEnabled: !editMode.isEditing && score != nil) {
            if let score { app.open(score, queue: queue) }
        })
        .swipeActions(edge: .trailing) {
            Button("Remove", systemImage: "minus.circle") { remove(item) }.tint(.orange)
        }
        .contextMenu {
            if let score {
                Button("Open in New Tab", systemImage: "plus.square.on.square") {
                    app.open(score, queue: queue, inNewTab: true)
                }
            }
            Menu("Move", systemImage: "arrow.up.arrow.down") {
                Button("To Top", systemImage: "arrow.up.to.line") { relocate(item, toTop: true) }
                Button("To Bottom", systemImage: "arrow.down.to.line") { relocate(item, toTop: false) }
            }
            Button("Remove", systemImage: "minus.circle", role: .destructive) { remove(item) }
        }
    }

    private func remove(_ item: SetlistItem) {
        guard let id = item.id else { return }
        let collections = app.collections
        Task { try? await collections.removeItems(ids: [id]) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        var ids = items.compactMap(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        let collections = app.collections
        Task { try? await collections.reorderItems(ids) }
    }

    private func relocate(_ item: SetlistItem, toTop: Bool) {
        var ids = items.compactMap(\.id)
        guard let id = item.id, let index = ids.firstIndex(of: id) else { return }
        ids.remove(at: index)
        if toTop { ids.insert(id, at: 0) } else { ids.append(id) }
        let collections = app.collections
        Task { try? await collections.reorderItems(ids) }
    }
}
