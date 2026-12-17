import GRDB
import SwiftUI
import UniformTypeIdentifiers

private struct BackupTransfer: Transferable {
    let backup: BackupFile

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .data) { item in
            try await BackupStore.shared.transferData(for: item.backup)
        }
        .suggestedFileName { $0.backup.url.lastPathComponent }
    }
}

private enum BackupsRoute: Hashable {
    case recentlyDeleted, recentlyUpdated
}

struct BackupsPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [BackupsRoute] = []
    @State private var updates: [CropBackup] = []

    var body: some View {
        NavigationStack(path: $path) {
            BackupsRoot(path: $path, updatedCount: updates.count)
                .navigationDestination(for: BackupsRoute.self) { route in
                    switch route {
                    case .recentlyDeleted: RecentlyDeletedView { path.removeLast() }
                    case .recentlyUpdated: RecentlyUpdatedView(backups: $updates) { path.removeLast() }
                    }
                }
        }
        .tint(Theme.panel.accent)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let observation = ValueObservation.tracking { db in try CropBackup.available(db) }
            do {
                for try await snapshot in observation.values(in: app.store.dbQueue) {
                    updates = snapshot
                }
            } catch {
                if !Task.isCancelled { app.errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct BackupsRoot: View {
    private static let contentInset: CGFloat = 20

    @Binding var path: [BackupsRoute]
    let updatedCount: Int
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @State private var backups: [BackupFile] = []
    @State private var isEditing = false
    @State private var selection = Set<BackupFile.ID>()
    @State private var working = false
    @State private var chosen: BackupFile?
    @State private var restoring: BackupFile?
    @State private var renaming: BackupFile?
    @State private var newName = ""
    @State private var importingCSV = false
    @State private var csvFile: ExportedFile?
    @State private var message: String?
    @State private var importingForScore = false
    @State private var forScoreProgress: (done: Int, total: Int)?

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Backups") {
                csvMenu
            } trailing: {
                PillTextButton(title: isEditing ? "Done" : "Edit") {
                    withAnimation(Motion.editToggle) { isEditing.toggle() }
                    selection = []
                }
                .accessibilityIdentifier("menu.backups.edit")
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                    .accessibilityIdentifier("menu.backups.close")
            }
            List {
                Section {
                    itemRow("Recently Deleted", symbol: "trash", count: library.trashedScores.count, route: .recentlyDeleted)
                    itemRow("Recently Updated", symbol: "archivebox", count: updatedCount, route: .recentlyUpdated)
                } header: {
                    header("Items")
                }
                .listSectionSeparator(.hidden, edges: .top)
                Section {
                    forScoreImportRow
                } header: {
                    header("Import")
                }
                .listSectionSeparator(.hidden, edges: .top)
                Section {
                    ForEach(backups) { backupRow($0) }
                    if backups.isEmpty {
                        Text("No backups yet. Tap + to create one.")
                            .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                            .listRowSeparator(.hidden)
                            .panelListRow()
                    }
                } header: {
                    header("Backups")
                }
                .listSectionSeparator(.hidden, edges: .top)
                Color.clear.frame(height: 70).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
            .contentMargins(.horizontal, Self.contentInset, for: .scrollContent)
        }
        .overlay(alignment: .bottom) { bottomButton }
        .cardPage()
        .disabled(working || forScoreProgress != nil)
        .onAppear(perform: reload)
        .confirmationDialog(chosen?.name ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), titleVisibility: .visible) {
            if let backup = chosen {
                Button("Restore\u{2026}") { restoring = backup }
                ShareLink(item: BackupTransfer(backup: backup),
                          preview: SharePreview(backup.url.lastPathComponent)) { Text("Share") }
                Button("Rename") { newName = backup.name; renaming = backup }
                Button("Delete", role: .destructive) { delete([backup]) }
            }
        } message: {
            Text(chosen.map { "\($0.sizeText) · \($0.createdAt.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        }
        .alert("Restore this backup?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Restore", role: .destructive) { if let restoring { restore(restoring) } }
        } message: {
            Text("Your current setlists, bookmarks and score details are replaced with the backup's. PDFs are not changed.")
        }
        .alert("Rename Backup", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename() }
        }
        .alert("Backups", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: {
            Text(message ?? "")
        }
        .fileImporter(isPresented: $importingForScore, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            importForScore(url)
        }
        .fileImporter(isPresented: $importingCSV, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { return }
            importCSV(url)
        }
    }

    private func header(_ title: String) -> some View {
        PanelSectionHeader(title: title, size: 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 2)
            .panelSectionHeader(leading: Self.contentInset, background: Theme.panel.card)
    }

    private var csvMenu: some View {
        Menu {
            Button("Export Metadata CSV", systemImage: "square.and.arrow.up") { exportCSV() }
            Button("Import Metadata CSV\u{2026}", systemImage: "square.and.arrow.down") { importingCSV = true }
        } label: {
            Image(systemName: "scroll")
                .font(.system(size: 19))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.panel.control, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panel.controlOutline))
        }
        .accessibilityLabel("CSV")
        .accessibilityIdentifier("menu.backups.csv")
        .sheet(item: $csvFile) { file in
            ActivityView(file: file)
        }
    }

    private func itemRow(_ title: String, symbol: String, count: Int, route: BackupsRoute) -> some View {
        Button { path.append(route) } label: {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(Theme.panel.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Text(count == 1 ? "1 Item" : "\(count) Items").font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.panel.tertiaryText)
            }
            .frame(minHeight: 73)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.backups.\(route == .recentlyDeleted ? "recentlyDeleted" : "recentlyUpdated")")
        .panelListRow()
    }

    private var forScoreImportRow: some View {
        Button { importingForScore = true } label: {
            HStack(spacing: 16) {
                Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 24)).foregroundStyle(Theme.panel.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import forScore Backup\u{2026}").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Text(forScoreStatus).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer()
                if forScoreProgress != nil { ProgressView().tint(Theme.panel.primaryText) }
            }
            .frame(minHeight: 73)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(forScoreProgress != nil)
        .accessibilityIdentifier("menu.backups.importForScore")
        .panelListRow()
    }

    private var forScoreStatus: String {
        guard let progress = forScoreProgress else { return "Metadata, setlists and annotations from a .4sb file" }
        return "Score \(progress.done) of \(progress.total)"
    }

    private func backupRow(_ backup: BackupFile) -> some View {
        let isSelected = selection.contains(backup.id)
        return HStack(spacing: 14) {
            if isEditing { SelectionCircle(isSelected: isSelected) }
            VStack(alignment: .leading, spacing: 2) {
                Text(backup.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Text(backup.sizeText).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer()
        }
        .frame(minHeight: 73)
        .contentShape(Rectangle())
        .onTapGesture {
            if isEditing {
                if isSelected { selection.remove(backup.id) } else { selection.insert(backup.id) }
            } else {
                chosen = backup
            }
        }
        .accessibilityAddTraits(.isButton)
        .externalDragDrop { $0.draggable(BackupTransfer(backup: backup)) }
        .accessibilityIdentifier("menu.backups.row.\(backup.name)")
        .panelListRow()
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { delete([backup]) }
        }
    }

    @ViewBuilder
    private var bottomButton: some View {
        if isEditing {
            PillTextButton(title: "Delete", isEnabled: !selection.isEmpty) {
                delete(backups.filter { selection.contains($0.id) })
            }
            .padding(.bottom, 20)
        } else {
            Button(action: create) {
                Group {
                    if working { ProgressView().tint(Theme.panel.primaryText) } else { Image(systemName: "plus").font(.system(size: 22)) }
                }
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(Theme.panel.control, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panel.ink.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .disabled(working)
            .accessibilityLabel("Create Backup")
            .accessibilityIdentifier("menu.backups.create")
            .padding(.bottom, 20)
        }
    }

    private func reload() {
        backups = BackupStore.shared.list()
        selection.formIntersection(backups.map(\.id))
    }

    private func create() {
        working = true
        let queue = app.store.dbQueue
        Task {
            do { try await BackupStore.shared.createManual(from: queue) } catch { message = error.localizedDescription }
            working = false
            reload()
        }
    }

    private func delete(_ doomed: [BackupFile]) {
        do { try BackupStore.shared.delete(doomed) } catch { message = error.localizedDescription }
        selection = []
        reload()
    }

    private func rename() {
        guard let renaming else { return }
        do { try BackupStore.shared.rename(renaming, to: newName) } catch { message = error.localizedDescription }
        reload()
    }

    private func restore(_ backup: BackupFile) {
        working = true
        Task {
            defer { working = false; reload() }
            do {
                try await app.restoreLibrary(backup)
                selection = []
                message = "Restored \(backup.name)."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func importForScore(_ url: URL) {
        let importer = ForScoreImporter(store: app.store, collections: app.collections)
        guard !app.restoringLibrary else { return }
        forScoreProgress = (0, 0)
        app.services.libraryAccess.startImport {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let summary = try await importer.importBackup(at: url) { done, total in
                    Task { @MainActor in if forScoreProgress != nil { forScoreProgress = (done, total) } }
                }
                message = summary.text
            } catch {
                message = "The backup could not be imported: \(error.localizedDescription)"
            }
            forScoreProgress = nil
        }
    }

    private func exportCSV() {
        do {
            let csv = MetadataCSV.export(library.scoresByTitle)
            csvFile = try ExportedFile(data: Data(csv.utf8), title: "Volti Metadata", kind: .csv)
        } catch { message = error.localizedDescription }
    }

    private func importCSV(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            message = "The CSV file could not be read."
            return
        }
        let originals = library.scores
        let updated = MetadataCSV.apply(text, to: originals)
        app.services.libraryAccess.startImport {
            await app.save(updated, originals: originals)
            message = "Updated \(updated.count) \(updated.count == 1 ? "score" : "scores") from the CSV."
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let file: ExportedFile

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [file] _, _, _, _ in file.discard() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Item lists

private struct RecentlyDeletedView: View {
    let onBack: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @State private var pendingPurge: [Score] = []

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Recently Deleted") {
                CircleIconButton(symbol: "chevron.left", label: "Back", action: onBack)
            } trailing: {
                Menu {
                    Button("Restore All", systemImage: "arrow.uturn.backward") { restore(library.trashedScores) }
                    Button("Delete All", systemImage: "trash", role: .destructive) { pendingPurge = library.trashedScores }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 44, height: 44).background(Theme.panel.control, in: Circle())
                }
                .disabled(library.trashedScores.isEmpty)
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
            }
            List {
                ForEach(library.trashedScores) { score in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(score.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                            Text(daysLeft(score)).font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                        }
                        Spacer()
                        Button("Restore") { restore([score]) }
                            .foregroundStyle(Theme.panel.accent)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("menu.backups.restore.\(score.title)")
                    }
                    .frame(minHeight: 60)
                    .panelListRow()
                    .swipeActions(edge: .trailing) {
                        DeleteSwipeButton { pendingPurge = [score] }
                    }
                }
                if library.trashedScores.isEmpty {
                    Text("Deleted scores stay here for 7 days.")
                        .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                        .listRowSeparator(.hidden)
                        .panelListRow()
                }
            }
            .darkPanelList()
            .contentMargins(.horizontal, 20, for: .scrollContent)
        }
        .cardPage()
        .confirmationDialog("Delete permanently?", isPresented: Binding(get: { !pendingPurge.isEmpty }, set: { if !$0 { pendingPurge = [] } }), titleVisibility: .visible) {
            Button("Delete \(pendingPurge.count == 1 ? "1 Item" : "\(pendingPurge.count) Items")", role: .destructive) {
                let doomed = pendingPurge
                let store = app.store
                Task { try? await store.deletePermanently(doomed) }
            }
        } message: {
            Text("The PDFs are removed and cannot be recovered.")
        }
    }

    private func daysLeft(_ score: Score) -> String {
        guard let deletedAt = score.deletedAt else { return "" }
        let remaining = deletedAt.addingTimeInterval(ScoreStore.trashRetention).timeIntervalSinceNow
        let days = max(0, Int((remaining / 86_400).rounded(.up)))
        return days == 1 ? "1 day" : "\(days) days"
    }

    private func restore(_ scores: [Score]) {
        let store = app.store
        Task {
            for score in scores {
                do { try await store.restoreFromTrash(score) } catch { app.errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct RecentlyUpdatedView: View {
    @Binding var backups: [CropBackup]
    let onBack: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @State private var isEditing = false
    @State private var selection: Set<String> = []
    @State private var recovering: CropBackup?
    @State private var pendingDelete: [CropBackup] = []
    @State private var working = false

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Recently Updated", topInset: 10, height: 64) {
                CircleIconButton(symbol: "chevron.left", label: "Back", action: onBack)
            } trailing: {
                if isEditing {
                    CircleIconButton(symbol: "checkmark", label: "Done", tint: .white, fill: Theme.status.destructive) {
                        setEditing(false)
                    }
                } else {
                    PillTextButton(title: "Edit", isEnabled: !backups.isEmpty) { setEditing(true) }
                    CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                }
            }
            .padding(.horizontal, -6)
            List {
                ForEach(backups) { backup in
                    if let score = app.library.score(id: backup.scoreID) {
                        row(backup, title: score.title)
                    }
                }
            }
            .darkPanelList()
            .contentMargins(.top, 42, for: .scrollContent)
            .contentMargins(.bottom, isEditing ? 64 : 0, for: .scrollContent)
        }
        .overlay(alignment: .bottom) {
            if isEditing { deleteButton.padding(.bottom, 10) }
        }
        .cardPage()
        .disabled(working)
        .onChange(of: backups) {
            selection.formIntersection(backups.map(\.id))
            if backups.isEmpty { setEditing(false) }
        }
        .background {
            // PanelPrompt clears its binding before it runs the selected action.
            let target = recovering
            PanelPrompt(isPresented: Binding(
                get: { recovering != nil }, set: { if !$0 { recovering = nil } }
            ), title: "Recover Item", action: "Restore Original", destructive: true,
                        alternative: .init(title: "Keep Both") { _ in
                            restore(target, keepBoth: true)
                        }) { _ in restore(target, keepBoth: false) }
        }
    }

    private func row(_ backup: CropBackup, title: String) -> some View {
        let selected = selection.contains(backup.id)
        let days = backup.daysRemaining()
        let remaining = days == 1 ? "1 day" : "\(days) days"
        let date = backup.createdAt.formatted(date: .numeric, time: .shortened)
        return Button {
            if isEditing {
                selection.formSymmetricDifference([backup.id])
            } else {
                recovering = backup
            }
        } label: {
            HStack(spacing: 12) {
                if isEditing { SelectionCircle(isSelected: selected) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(title) (automatic backup)")
                        .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Text(verbatim: "\(date) - \(remaining) remaining")
                        .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.backups.updated.\(backup.scoreID)")
        .panelListRow(selected: selected)
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 16 }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !isEditing {
                DeleteSwipeButton { delete([backup]) }
            }
        }
    }

    private var deleteButton: some View {
        CircleIconButton(symbol: "trash", label: "Delete") {
            pendingDelete = backups.filter { selection.contains($0.id) }
        }
        .disabled(selection.isEmpty)
        .confirmationDialog("Delete permanently?", isPresented: Binding(
            get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } }
        ), titleVisibility: .visible, presenting: pendingDelete) { doomed in
            Button("Delete", role: .destructive) { delete(doomed) }
        } message: { _ in
            Text("The selected automatic backups will be removed.")
        }
    }

    private func setEditing(_ editing: Bool) {
        withAnimation(Motion.editToggle) { isEditing = editing }
        selection = []
        pendingDelete = []
    }

    private func delete(_ backups: [CropBackup]) {
        perform { try await app.store.deleteCropBackups(backups) }
    }

    private func restore(_ backup: CropBackup?, keepBoth: Bool) {
        guard let backup else { return }
        perform { try await app.services.restoreCropBackup(backup, keepBoth: keepBoth, from: app) }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do { try await action() } catch { app.errorMessage = error.localizedDescription }
        }
    }
}
