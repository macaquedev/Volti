import SwiftUI

struct DropboxBrowserView: View {
    enum SortKey: String, CaseIterable { case name = "Name", date = "Date Modified" }

    let service: DropboxService
    let folder: DropboxFolder
    var onChoose: ((DropboxFolder) -> Void)?

    @State private var entries: [DropboxEntry] = []
    @State private var loading = false
    @State private var loadError: String?
    @State private var searchText = ""
    @State private var sortKey = SortKey.name
    @State private var ascending = true
    @State private var selection = Set<String>()
    @State private var editMode = EditMode.inactive
    @State private var showingUpload = false
    @State private var pendingDownload: PendingDownload?

    private struct PendingDownload {
        let entries: [DropboxEntry]
        let conflicts: Set<String>
    }

    private var isPicker: Bool { onChoose != nil }
    private var account: DropboxAccount { folder.account }

    private var visibleEntries: [DropboxEntry] {
        let filtered = searchText.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind == .folder }
            let order: Bool = switch sortKey {
            case .name: lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .date: (lhs.serverModified ?? .distantPast) < (rhs.serverModified ?? .distantPast)
            }
            return ascending ? order : !order
        }
        return isPicker ? sorted.filter { $0.kind == .folder } : sorted
    }

    var body: some View {
        List(selection: $selection) {
            if let loadError { Text(loadError).foregroundStyle(.red) }
            ForEach(visibleEntries) { entry in
                row(entry).tag(entry.id).selectionDisabled(!entry.isPDF)
            }
        }
        .environment(\.editMode, $editMode)
        .overlay {
            if loading && entries.isEmpty { ProgressView() }
            else if !loading && visibleEntries.isEmpty && loadError == nil {
                ContentUnavailableView(searchText.isEmpty ? "Empty Folder" : "No Results", systemImage: "folder")
            }
        }
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "Search this folder")
        .refreshable { await load() }
        .task { await load() }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { TransferBar(service: service) }
        .sheet(isPresented: $showingUpload) {
            DropboxUploadPicker(service: service, account: account, folderPath: folder.path, remoteNames: Set(entries.map { $0.name.lowercased() }))
        }
        .confirmationDialog(
            "Some files already exist", isPresented: Binding(get: { pendingDownload != nil }, set: { if !$0 { pendingDownload = nil } }),
            titleVisibility: .visible
        ) {
            Button("Duplicate") { resolve(.duplicate) }
            Button("Overwrite", role: .destructive) { resolve(.overwrite) }
            Button("Cancel", role: .cancel) { pendingDownload = nil }
        } message: {
            Text("\(pendingDownload?.conflicts.count ?? 0) file(s) with the same name are already in your library.")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let onChoose {
            ToolbarItem(placement: .confirmationAction) {
                Button("Choose This Folder") { onChoose(folder) }
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                TransferStopButton(center: service.transfers)
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort by", selection: $sortKey) {
                        ForEach(SortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Ascending", isOn: $ascending)
                }
                Button("Check for Updates", systemImage: "arrow.triangle.2.circlepath") { service.checkForUpdates(account: account) }
                NavigationLink(value: DropboxAccountSettingsRoute(account: account)) { Image(systemName: "gearshape") }
                Button("Upload", systemImage: "plus") { showingUpload = true }
                EditButton()
            }
            ToolbarItem(placement: .bottomBar) {
                if editMode.isEditing {
                    Button("Download \(selection.count) Selected", systemImage: "arrow.down.circle") {
                        requestDownload(entries.filter { selection.contains($0.id) })
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: DropboxEntry) -> some View {
        switch entry.kind {
        case .folder:
            NavigationLink(value: DropboxFolder(account: account, path: entry.pathLower, title: entry.name)) {
                Label(entry.name, systemImage: "folder")
            }
        case .file:
            Button { requestDownload([entry]) } label: { fileLabel(entry) }
                .buttonStyle(.plain)
                .disabled(!entry.isPDF || isPicker)
                .swipeActions(edge: .trailing) {
                    if entry.isPDF {
                        Button("Download", systemImage: "arrow.down.circle") { requestDownload([entry]) }.tint(.blue)
                    }
                }
        }
    }

    private func fileLabel(_ entry: DropboxEntry) -> some View {
        let local = service.originIndex["\(account.id)|\(entry.id)"]
        return HStack {
            Image(systemName: entry.isPDF ? "doc.richtext" : "doc").frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(2)
                Text(detail(entry)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let local {
                if local.dropboxRev == entry.rev {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(.orange)
                }
            }
        }
        .foregroundStyle(entry.isPDF ? .primary : .tertiary)
        .contentShape(Rectangle())
    }

    private func detail(_ entry: DropboxEntry) -> String {
        [entry.size.map { $0.formatted(.byteCount(style: .file)) },
         entry.serverModified?.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        guard let client = service.client(for: account) else { return }
        loading = true
        defer { loading = false }
        do {
            entries = try await client.listFolderEntirely(path: folder.path, recursive: false).entries
            loadError = nil
            await service.reloadState()
        } catch {
            loadError = error.localizedDescription
            service.noteFailure(error, account: account)
        }
    }

    private func requestDownload(_ chosen: [DropboxEntry]) {
        let pdfs = chosen.filter(\.isPDF)
        guard !pdfs.isEmpty else { return }
        Task {
            let conflicts = await service.conflicts(for: pdfs, account: account)
            if conflicts.isEmpty {
                service.download(pdfs, from: account, policy: .duplicate)
                selection.removeAll()
            } else {
                pendingDownload = PendingDownload(entries: pdfs, conflicts: conflicts)
            }
        }
    }

    private func resolve(_ policy: ConflictPolicy) {
        guard let pending = pendingDownload else { return }
        let clean = pending.entries.filter { !pending.conflicts.contains($0.id) }
        let conflicting = pending.entries.filter { pending.conflicts.contains($0.id) }
        service.download(clean, from: account, policy: .duplicate)
        service.download(conflicting, from: account, policy: policy)
        pendingDownload = nil
        selection.removeAll()
    }
}
