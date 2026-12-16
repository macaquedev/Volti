import SwiftUI

struct SetlistShareSheet: View {
    let setlist: Setlist
    @Environment(LibraryModel.self) private var library
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var annotated = false
    @State private var prepared: ExportedPDF?
    @State private var preparing = false
    @State private var failure: String?

    var body: some View {
        let entries = library.items(in: setlist.id)
        let scores = entries.compactMap { library.score(id: $0.scoreID) }
        let titles = entries.map { library.score(id: $0.scoreID)?.title ?? $0.placeholderTitle ?? "Missing score" }
        NavigationStack {
            Form {
                ShareLink(item: ([setlist.title] + titles).joined(separator: "\n")) {
                    Label("Text List", systemImage: "list.bullet")
                }
                Section {
                    Toggle("Include Annotations", isOn: $annotated)
                        .disabled(preparing)
                        .onChange(of: annotated) { prepared?.discard(); prepared = nil; failure = nil }
                    if let prepared {
                        ShareLink(item: prepared.url) { Label("Share PDF", systemImage: "square.and.arrow.up") }
                    } else if preparing {
                        ProgressView("Preparing PDF")
                    } else {
                        Button("Prepare PDF", systemImage: "doc") { prepare(scores) }
                            .disabled(scores.isEmpty)
                    }
                    if let failure { Text(failure).foregroundStyle(.red) }
                } footer: {
                    if scores.count < entries.count { Text("Placeholders appear only in the text list.") }
                }
            }
            .navigationTitle("Share “\(setlist.title)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .onDisappear { prepared?.discard() }
    }

    private func prepare(_ scores: [Score]) {
        let name = setlist.title
        let includeAnnotations = annotated
        preparing = true
        Task {
            defer { preparing = false }
            do {
                prepared = try await app.store.exportPDF(scores, named: name, annotated: includeAnnotations)
            } catch { failure = error.localizedDescription }
        }
    }
}
