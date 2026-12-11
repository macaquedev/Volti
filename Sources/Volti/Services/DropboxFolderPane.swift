import SwiftUI

enum DropboxSortKey: String, CaseIterable {
    case name = "Name", date = "Date Modified", size = "Size"
}

/// Right-hand pane of the Services screen: one Dropbox folder as an A–Z sectioned list.
struct DropboxFolderPane: View {
    private static let contentInset: CGFloat = 24

    let service: DropboxService
    let folder: DropboxFolder
    let state: ServicesState

    @Environment(ShellModel.self) private var shell
    @AppStorage("services.sort") private var sortKey = DropboxSortKey.name
    @AppStorage("services.ascending") private var ascending = true
    @State private var entries: [DropboxEntry] = []
    @State private var loading = false
    @State private var loadError: String?
    @State private var query = ""
    @State private var isEditing = false
    @State private var selection = Set<String>()
    @State private var showingUpload = false
    @State private var showingTransfers = false
    @State private var namingFolder = false
    @State private var newFolderName = ""
    @State private var inspected: DropboxEntry?
    @State private var pendingDownload: PendingDownload?

    private struct PendingDownload {
        let entries: [DropboxEntry]
        let conflicts: Set<String>
    }

    private var account: DropboxAccount { folder.account }

    private var visible: [DropboxEntry] {
        let filtered = query.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(query) }
        return filtered.sorted { lhs, rhs in
            let order: Bool = switch sortKey {
            case .name: lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .date: (lhs.serverModified ?? .distantPast) < (rhs.serverModified ?? .distantPast)
            case .size: (lhs.size ?? 0) < (rhs.size ?? 0)
            }
            return ascending ? order : !order
        }
    }

    private var sections: [(letter: String, entries: [DropboxEntry])] {
        guard sortKey == .name else { return [("", visible)] }
        var result: [(letter: String, entries: [DropboxEntry])] = []
        for entry in visible {
            let letter = SortKey.sectionLetter(entry.name)
            if result.last?.letter == letter { result[result.count - 1].entries.append(entry) } else { result.append((letter, [entry])) }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            FindField(text: $query, prompt: "Search", identifier: "menu.services.search")
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            ScrollViewReader { proxy in
                List {
                    if let loadError {
                        Text(loadError).foregroundStyle(Theme.status.destructive).panelListRow()
                    }
                    ForEach(sections, id: \.letter) { section in
                        Section {
                            ForEach(section.entries) { row($0) }
                        } header: {
                            if !section.letter.isEmpty {
                                PanelSectionHeader(title: section.letter, size: 20)
                                    .padding(.vertical, 4)
                                    .panelSectionHeader(leading: Self.contentInset, background: Theme.panel.sidebar)
                                    .id(section.letter)
                            }
                        }
                        .listSectionSeparator(.hidden, edges: .top)
                    }
                    Color.clear.frame(height: 80).listRowSeparator(.hidden).panelListRow()
                }
                .darkPanelList()
                .listStyle(.plain)
                .contentMargins(.leading, Self.contentInset, for: .scrollContent)
                .contentMargins(.trailing, 40, for: .scrollContent)
                .refreshable { await load() }
                .overlay(alignment: .trailing) {
                    if sortKey == .name && sections.count > 1 {
                        AlphabetIndexStrip(letters: sections.map(\.letter)) { proxy.scrollTo($0, anchor: .top) }
                            .padding(.vertical, 20)
                            .padding(.trailing, 6)
                    }
                }
                .overlay {
                    if loading && entries.isEmpty {
                        ProgressView().tint(Theme.panel.primaryText)
                    } else if !loading && visible.isEmpty && loadError == nil {
                        Text(query.isEmpty ? "Empty Folder" : "No Results")
                            .font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { bottomBar }
        .task { await load() }
        .sheet(isPresented: $showingUpload) {
            DropboxUploadPicker(service: service, account: account, folderPath: folder.path, remoteNames: Set(entries.map { $0.name.lowercased() }))
        }
        .alert("New Folder", isPresented: $namingFolder) {
            TextField("Name", text: $newFolderName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Create") { createFolder() }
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

    private var header: some View {
        HStack(spacing: 10) {
            if !state.pages.isEmpty {
                CircleIconButton(symbol: "chevron.left", label: "Back") { state.pages.removeLast() }
                    .accessibilityIdentifier("menu.services.back")
            }
            Text(folder.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText).lineLimit(1)
                .padding(.leading, state.pages.isEmpty ? Self.contentInset - 16 : 0)
            Spacer()
            PillTextButton(title: isEditing ? "Done" : "Edit") {
                withAnimation { isEditing.toggle() }
                selection = []
            }
            .accessibilityIdentifier("menu.services.edit")
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                .accessibilityIdentifier("menu.services.close")
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
    }

    @ViewBuilder
    private func row(_ entry: DropboxEntry) -> some View {
        let isSelected = selection.contains(entry.id)
        HStack(spacing: 14) {
            if isEditing && entry.isPDF { SelectionCircle(isSelected: isSelected) }
            switch entry.kind {
            case .folder:
                Image(systemName: "folder.fill").font(.system(size: 26)).foregroundStyle(Theme.panel.accent).frame(width: 34)
                Text(entry.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.panel.tertiaryText)
            case .file:
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.system(size: 17)).foregroundStyle(entry.isPDF ? Theme.panel.primaryText : Theme.panel.disabledText).lineLimit(2)
                    Text(entry.size.map { $0.formatted(.byteCount(style: .file)) } ?? "")
                        .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
                Spacer()
                syncBadge(entry)
                InfoButton(identifier: "menu.services.info.\(entry.name)") { inspected = entry }
                    .popover(isPresented: Binding(get: { inspected == entry }, set: { if !$0 { inspected = nil } })) {
                        EntryInfo(entry: entry, local: localScore(entry))
                    }
            }
        }
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .onTapGesture { tap(entry) }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(entry) }
        .accessibilityIdentifier("menu.services.row.\(entry.name)")
        .panelListRow()
        .swipeActions(edge: .trailing) {
            if entry.isPDF {
                Button("Download", systemImage: "arrow.down.circle") { requestDownload([entry]) }.tint(Theme.panel.swipeAction)
            }
        }
    }

    private func localScore(_ entry: DropboxEntry) -> Score? { service.originIndex["\(account.id)|\(entry.id)"] }

    @ViewBuilder
    private func syncBadge(_ entry: DropboxEntry) -> some View {
        if let local = localScore(entry) {
            Image(systemName: local.dropboxRev == entry.rev ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(local.dropboxRev == entry.rev ? Theme.status.synced : Theme.status.outOfSync)
                .accessibilityLabel(local.dropboxRev == entry.rev ? "In library" : "Update available")
        }
    }

    private func tap(_ entry: DropboxEntry) {
        switch entry.kind {
        case .folder:
            state.pages.append(.folder(DropboxFolder(account: account, path: entry.pathLower, title: entry.name)))
        case .file:
            guard entry.isPDF else { return }
            if isEditing {
                if selection.contains(entry.id) { selection.remove(entry.id) } else { selection.insert(entry.id) }
            } else {
                requestDownload([entry])
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if isEditing {
                PillTextButton(title: "Download \(selection.count)", isEnabled: !selection.isEmpty, isProminent: true) {
                    requestDownload(entries.filter { selection.contains($0.id) })
                }
                .accessibilityIdentifier("menu.services.downloadSelected")
                Spacer()
            } else {
                Spacer()
                GlassButtonGroup {
                    GlassIcon(symbol: "plus", label: "Upload Scores", identifier: "menu.services.upload") { showingUpload = true }
                    GlassIcon(symbol: "folder.badge.plus", label: "New Folder", identifier: "menu.services.newFolder") {
                        newFolderName = ""
                        namingFolder = true
                    }
                    GlassIcon(symbol: "gearshape", label: "Account Settings", identifier: "menu.services.accountSettings") {
                        state.pages.append(.accountSettings(account))
                    }
                    sortMenu
                }
                GlassCircleButton(symbol: service.transfers.isActive ? "tray.and.arrow.down.fill" : "tray", label: "Transfers", identifier: "menu.services.transfers") {
                    showingTransfers = true
                }
                .popover(isPresented: $showingTransfers) { TransfersList(service: service).frame(width: 360) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .panelSurface()
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortKey) {
                ForEach(DropboxSortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Ascending", isOn: $ascending)
            Divider()
            Button("Check for Updates", systemImage: "arrow.triangle.2.circlepath") { service.checkForUpdates(account: account) }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 21)).foregroundStyle(Theme.panel.primaryText).frame(width: 46, height: 46)
        }
        .accessibilityLabel("Sort")
        .accessibilityIdentifier("menu.services.sort")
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

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            if await service.createFolder(named: name, in: folder.path, account: account) { await load() }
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
        service.download(pending.entries.filter { !pending.conflicts.contains($0.id) }, from: account, policy: .duplicate)
        service.download(pending.entries.filter { pending.conflicts.contains($0.id) }, from: account, policy: policy)
        pendingDownload = nil
        selection.removeAll()
    }
}

private struct EntryInfo: View {
    let entry: DropboxEntry
    let local: Score?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.name).font(.headline)
            LabeledContent("Size", value: entry.size.map { $0.formatted(.byteCount(style: .file)) } ?? "–")
            LabeledContent("Modified", value: entry.serverModified?.formatted(date: .abbreviated, time: .shortened) ?? "–")
            LabeledContent("Path", value: entry.pathDisplay)
            LabeledContent("In library", value: local == nil ? "No" : (local?.dropboxRev == entry.rev ? "Up to date" : "Older version"))
        }
        .padding(20)
        .frame(width: 340)
    }
}

/// Running, failed and finished transfers, shown from the tray button.
struct TransfersList: View {
    let service: DropboxService

    var body: some View {
        let items = service.transfers.items
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transfers").font(.headline)
                Spacer()
                if service.transfers.isActive {
                    Button("Stop", role: .destructive) { service.transfers.cancelAll() }
                } else if !items.isEmpty {
                    Button("Clear") {
                        service.transfers.clearFinished()
                        service.statusMessage = nil
                    }
                }
            }
            if items.isEmpty {
                Text("No transfers.").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items.reversed()) { item in
                        HStack {
                            Image(systemName: item.direction == .download ? "arrow.down.circle" : "arrow.up.circle")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).lineLimit(1)
                                switch item.state {
                                case .running: ProgressView(value: item.progress)
                                case .finished: Text("Done").font(.caption).foregroundStyle(.secondary)
                                case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                                case .failed(let message): Text(message).font(.caption).foregroundStyle(Theme.status.destructive)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
            if let message = service.statusMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

struct DropboxCodeEntryView: View {
    let service: DropboxService
    @Environment(\.dismiss) private var dismiss
    @State private var authorizationURL: URL?
    @State private var code = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Authorize") {
                    if let authorizationURL {
                        Link("Open Dropbox in Safari", destination: authorizationURL)
                    }
                }
                Section("2. Paste the code Dropbox shows") {
                    TextField("Authorization code", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("Sign In with Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign In") {
                        working = true
                        Task {
                            if await service.signIn(withCode: code) { dismiss() }
                            working = false
                        }
                    }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || working)
                }
            }
            .onAppear { authorizationURL = service.manualAuthorizationURL() }
        }
        .panelSurface()
    }
}
