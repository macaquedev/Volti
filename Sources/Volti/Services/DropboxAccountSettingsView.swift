import SwiftUI

struct DropboxAccountSettingsView: View {
    let service: DropboxService
    let account: DropboxAccount
    let onBack: () -> Void
    @Environment(ShellModel.self) private var shell
    @State private var choosingFolder = false

    private var config: DropboxSyncConfig? { service.syncConfigs[account.id] }
    private var removed: [Score] { service.removedScores.filter { $0.dropboxAccountID == account.id } }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(account.displayName).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                HStack {
                    CircleIconButton(symbol: "chevron.left", label: "Back", action: onBack)
                        .accessibilityIdentifier("menu.services.back")
                    Spacer()
                    CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 64)
            form
        }
        .sheet(isPresented: $choosingFolder) {
            DropboxFolderPicker(service: service, account: account, onChoose: choose) { choosingFolder = false }
        }
        .task { await service.reloadState() }
    }

    private var form: some View {
        Form {
            Section {
                Button("Check for Updates Now", systemImage: "arrow.triangle.2.circlepath") {
                    service.checkForUpdates(account: account)
                }
            } footer: {
                Text("Downloaded scores are re-downloaded when their Dropbox version changes. Your annotations and metadata stay attached. This also runs whenever the app opens.")
            }

            Section {
                Toggle("Synced Folder", isOn: Binding(
                    get: { config != nil },
                    set: { enabled in
                        if enabled { choosingFolder = true } else { Task { await service.disableSync(account: account) } }
                    }))
                if let config {
                    Button { choosingFolder = true } label: {
                        LabeledContent("Folder", value: config.folderDisplay.isEmpty ? "Dropbox" : config.folderDisplay)
                    }
                    Toggle("Include Subfolders", isOn: binding(\.includeSubfolders, resetting: true))
                    Toggle("Upload Local Imports", isOn: binding(\.uploadLocalImports))
                    Button("Sync Now", systemImage: "arrow.clockwise") { service.syncNow(account: account) }
                    if let last = config.lastSyncedAt {
                        LabeledContent("Last synced", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            } header: {
                Text("Automatic Sync")
            } footer: {
                Text("New and changed PDFs are downloaded automatically. Scores deleted on Dropbox are never removed from your library without asking. Uploading local imports sends every score that isn't already on Dropbox to the synced folder.")
            }

            if !removed.isEmpty {
                Section("Removed from Dropbox") {
                    ForEach(removed) { score in
                        VStack(alignment: .leading) {
                            Text(score.title)
                            Text("No longer on Dropbox").font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) { Task { await service.removeFromLibrary(score) } }
                            Button("Keep", systemImage: "checkmark") { Task { await service.keepLocally(score) } }.tint(Theme.panel.swipeAction)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .tint(Theme.panel.accent)
        .frame(maxWidth: 640)
    }

    private func choose(_ folder: DropboxFolder) {
        let existing = config
        let updated = DropboxSyncConfig(
            accountID: account.id, folderPath: folder.path, folderDisplay: folder.path.isEmpty ? "" : folder.title,
            includeSubfolders: existing?.includeSubfolders ?? true, uploadLocalImports: existing?.uploadLocalImports ?? false,
            cursor: nil, lastSyncedAt: nil)
        choosingFolder = false
        Task {
            await service.updateSyncConfig(updated, resetting: true)
            service.syncNow(account: account)
        }
    }

    private func binding(_ keyPath: WritableKeyPath<DropboxSyncConfig, Bool>, resetting: Bool = false) -> Binding<Bool> {
        Binding(
            get: { config?[keyPath: keyPath] ?? false },
            set: { value in
                guard var updated = config else { return }
                updated[keyPath: keyPath] = value
                Task { await service.updateSyncConfig(updated, resetting: resetting) }
            })
    }
}
