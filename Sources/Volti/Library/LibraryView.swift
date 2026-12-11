import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var model = LibraryViewModel()
    @State private var showingImporter = false
    @State private var showingSettings = false
    @State private var pendingDelete: Score?

    var body: some View {
        @Bindable var app = app
        NavigationStack {
            ScrollViewReader { proxy in
                list(proxy: proxy)
            }
            .navigationTitle("Library")
            .searchable(text: $model.searchText, prompt: "Title or composer")
            .toolbar { toolbar }
            .overlay { if model.scores.isEmpty { emptyState } }
        }
        .task { await model.observe(app.store.dbQueue) }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await app.importFiles(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let names = app.store.copyIntoDocuments(urls)
            Task { await app.importCopiedFiles(named: names) }
            return !names.isEmpty
        }
        .sheet(isPresented: $showingSettings) { SettingsView() }
        .fullScreenCover(item: $app.scoreToOpen) { score in
            ReaderView(score: score)
        }
        .confirmationDialog(
            "Delete \(pendingDelete?.title ?? "score")?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete PDF", role: .destructive) {
                if let score = pendingDelete { Task { await app.delete(score) } }
                pendingDelete = nil
            }
        } message: {
            Text("The file is removed from Files as well.")
        }
        .alert("Error", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func list(proxy: ScrollViewProxy) -> some View {
        List {
            if model.sort == .title {
                ForEach(model.sections) { section in
                    Section(section.letter) {
                        ForEach(section.scores) { row($0) }
                    }
                    .id(section.letter)
                }
            } else {
                ForEach(model.visibleScores) { row($0) }
            }
        }
        .listStyle(.plain)
        .overlay(alignment: .trailing) {
            if model.showsIndex {
                AlphabetIndexStrip(letters: model.sections.map(\.letter)) { letter in
                    proxy.scrollTo(letter, anchor: .top)
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func row(_ score: Score) -> some View {
        Button { app.open(score) } label: {
            ScoreRow(score: score, fileURL: app.store.fileURL(for: score))
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("Delete", role: .destructive) { pendingDelete = score }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                Picker("Sort", selection: $model.sort) {
                    ForEach(LibrarySort.allCases) { Text($0.label).tag($0) }
                }
            }
            Button("Import", systemImage: "plus") { showingImporter = true }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No scores",
            systemImage: "music.note.list",
            description: Text("Import PDFs, drop them here, or add them through the Files app.")
        )
    }
}
