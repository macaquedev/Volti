import SwiftUI

struct BookmarkDraft: Identifiable {
    let id = UUID()
    var existing: PageBookmark?
    var title: String
    var startPage: Int
    var endPage: Int?

    init(page: Int, title: String) {
        self.title = title
        startPage = page
    }

    init(bookmark: PageBookmark) {
        existing = bookmark
        title = bookmark.title
        startPage = bookmark.startPage
        endPage = bookmark.endPage
    }
}

struct BookmarkEditor: View {
    let model: ReaderModel
    @State var draft: BookmarkDraft
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(model: ReaderModel, draft: BookmarkDraft) {
        self.model = model
        _draft = State(initialValue: draft)
    }

    private var isItem: Binding<Bool> {
        Binding(
            get: { draft.endPage != nil },
            set: { draft.endPage = $0 ? max(draft.startPage, draft.endPage ?? draft.startPage) : nil })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Title", text: $draft.title) }
                Section {
                    Picker("Type", selection: isItem) {
                        Text("Page").tag(false)
                        Text("Item").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Stepper("Start page: \(draft.startPage + 1)", value: $draft.startPage, in: 0...max(0, model.pageCount - 1))
                    if let end = draft.endPage {
                        Stepper(
                            "End page: \(end + 1)",
                            value: Binding(get: { end }, set: { draft.endPage = $0 }),
                            in: draft.startPage...max(draft.startPage, model.pageCount - 1))
                    }
                }
            }
            .navigationTitle(draft.existing == nil ? "New Bookmark" : "Edit Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", systemImage: "checkmark.circle.fill") { save() }
                        .labelStyle(.iconOnly)
                        .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let scoreID = model.score.id else { return }
        let collections = app.collections
        let value = draft
        Task {
            if var existing = value.existing {
                existing.title = value.title
                existing.startPage = value.startPage
                existing.endPage = value.endPage
                try? await collections.updateBookmark(existing)
            } else {
                try? await collections.addBookmark(scoreID: scoreID, title: value.title, startPage: value.startPage, endPage: value.endPage)
            }
        }
        dismiss()
    }
}
