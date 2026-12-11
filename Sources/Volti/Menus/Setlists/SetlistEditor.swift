import SwiftUI

struct SetlistEditor: View {
    let setlist: Setlist
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var placeholderName = ""
    @State private var askingPlaceholder = false

    private var items: [SetlistItem] { library.items(in: setlist.id) }

    private var libraryScores: [Score] {
        query.isEmpty ? library.scoresByTitle : library.scoresByTitle.filter {
            $0.title.localizedCaseInsensitiveContains(query) || ($0.composer?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                currentPane
                Divider()
                libraryPane
            }
            .navigationTitle(setlist.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .alert("Placeholder", isPresented: $askingPlaceholder) {
                TextField("Name", text: $placeholderName).alertTextField()
                Button("Cancel", role: .cancel) {}
                Button("Add") { addPlaceholder() }
            }
        }
    }

    private var currentPane: some View {
        List {
            Section {
                ForEach(items) { item in
                    let score = library.score(id: item.scoreID)
                    Text(score?.title ?? item.placeholderTitle ?? "Missing score").italic(score == nil)
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { items[$0].id }
                    let collections = app.collections
                    Task { try? await collections.removeItems(ids: ids) }
                }
            } header: {
                HStack {
                    Text("In Setlist")
                    Spacer()
                    Menu {
                        Button("Add Current Score", systemImage: "doc") { addCurrent() }.disabled(tabs.active == nil)
                        Button("Add Placeholder…", systemImage: "text.badge.plus") { placeholderName = ""; askingPlaceholder = true }
                    } label: { Image(systemName: "plus") }
                }
            }
        }
        .listStyle(.plain)
    }

    private var libraryPane: some View {
        List {
            Section {
                ForEach(libraryScores) { score in
                    VStack(alignment: .leading) {
                        Text(score.title)
                        if let composer = score.composer { Text(composer).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { add([score]) }
                }
            } header: {
                HStack {
                    Text("Library")
                    Spacer()
                    Button("Add All", systemImage: "checkmark") { add(libraryScores) }.labelStyle(.iconOnly)
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Find")
    }

    private func add(_ scores: [Score]) {
        guard let setlistID = setlist.id else { return }
        let ids = scores.compactMap(\.id)
        let collections = app.collections
        Task { try? await collections.append(scoreIDs: ids, to: setlistID) }
    }

    private func addCurrent() {
        if let score = tabs.active?.score { add([score]) }
    }

    private func addPlaceholder() {
        let name = placeholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let setlistID = setlist.id else { return }
        let collections = app.collections
        Task { try? await collections.appendPlaceholder(name, to: setlistID) }
    }
}
