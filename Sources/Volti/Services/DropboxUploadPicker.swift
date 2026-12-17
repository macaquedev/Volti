import GRDB
import SwiftUI

struct DropboxUploadPicker: View {
    let service: DropboxService
    let account: DropboxAccount
    let folderPath: String
    let remoteNames: Set<String>

    @Environment(\.dismiss) private var dismiss
    @State private var scores: [Score] = []
    @State private var selection = Set<Int64>()
    @State private var searchText = ""
    @State private var askingAboutConflicts = false

    private var chosen: [Score] { scores.filter { $0.id.map(selection.contains) ?? false } }
    private var conflicts: [Score] { chosen.filter { remoteNames.contains($0.filename.lowercased()) } }

    private var visible: [Score] {
        searchText.isEmpty ? scores : scores.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) || $0.filename.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            List(visible, selection: $selection) { score in
                VStack(alignment: .leading) {
                    Text(score.title)
                    Text(score.filename).font(.caption).foregroundStyle(.secondary)
                }
                .tag(score.id ?? 0)
            }
            .environment(\.editMode, .constant(.active))
            .searchable(text: $searchText)
            .navigationTitle("Upload to Dropbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Upload \(selection.count)") { begin() }.disabled(selection.isEmpty)
                }
            }
            .task {
                scores = (try? await service.store.dbQueue.read { try Score.available.order(Column("title")).fetchAll($0) }) ?? []
            }
            .confirmationDialog("Some files already exist in this folder", isPresented: $askingAboutConflicts, titleVisibility: .visible) {
                Button("Duplicate") { upload(overwriting: []) }
                Button("Overwrite", role: .destructive) { upload(overwriting: Set(conflicts.map(\.filename))) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func begin() {
        if conflicts.isEmpty { upload(overwriting: []) } else { askingAboutConflicts = true }
    }

    private func upload(overwriting: Set<String>) {
        service.upload(chosen, to: folderPath, account: account, overwriting: overwriting)
        dismiss()
    }
}
