import SwiftUI

/// Sheet for choosing a Dropbox folder (folders only); pushes subfolders within its own stack.
struct DropboxFolderPicker: View {
    let service: DropboxService
    let account: DropboxAccount
    let onChoose: (DropboxFolder) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            DropboxFolderPickerPage(service: service, folder: DropboxFolder(account: account, path: "", title: "Dropbox"), onChoose: onChoose)
                .navigationDestination(for: DropboxFolder.self) {
                    DropboxFolderPickerPage(service: service, folder: $0, onChoose: onChoose)
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) } }
        }
        .panelSurface()
    }
}

private struct DropboxFolderPickerPage: View {
    let service: DropboxService
    let folder: DropboxFolder
    let onChoose: (DropboxFolder) -> Void
    @State private var folders: [DropboxEntry] = []
    @State private var loading = false
    @State private var loadError: String?

    var body: some View {
        List {
            if let loadError { Text(loadError).foregroundStyle(Theme.status.destructive) }
            ForEach(folders) { entry in
                NavigationLink(value: DropboxFolder(account: folder.account, path: entry.pathLower, title: entry.name)) {
                    Label(entry.name, systemImage: "folder")
                }
            }
        }
        .overlay {
            if loading && folders.isEmpty { ProgressView() }
            else if !loading && folders.isEmpty && loadError == nil {
                ContentUnavailableView("No Subfolders", systemImage: "folder")
            }
        }
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Choose This Folder") { onChoose(folder) } }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = service.client(for: folder.account) else { return }
        loading = true
        defer { loading = false }
        do {
            folders = try await client.listFolderEntirely(path: folder.path, recursive: false).entries
                .filter { $0.kind == .folder }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            service.noteFailure(error, account: folder.account)
        }
    }
}
