import SwiftUI

struct CSVImportBrowser: View {
    let close: () -> Void
    let select: (DiskFile) -> Void

    private typealias Sort = DelimitedFileDirectory.Sort
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var back
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("menu.backups.import.sort") private var sort = Sort.filename
    @State private var files: [DiskFile] = []
    @State private var pendingDelete: DiskFile?
    @State private var failure: String?

    private var directory: DelimitedFileDirectory { DelimitedFileDirectory(directory: app.store.documentsURL) }

    var body: some View {
        let sorted = files.sorted(by: sort.precedes)
        VStack(spacing: 0) {
            CardHeader(title: "Import", topInset: 10, horizontalInset: 10, height: 64) {
                GlassCircleButton(symbol: "chevron.left", label: "Back", identifier: "menu.backups.import.back", size: 44) {
                    back()
                }
            } trailing: {
                sortMenu
                GlassCircleButton(symbol: "xmark", label: "Close", identifier: "menu.backups.import.close", size: 44, action: close)
            }
            List(sorted, id: \.self) { file in
                row(file, first: sorted.first == file)
            }
            .darkPanelList()
        }
        .cardPage()
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            let folder = directory
            do {
                let rows = try await Task.detached { try folder.files() }.value
                if !Task.isCancelled { files = rows }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
        .background {
            // PanelPrompt clears its binding before submission. Keep the exact file shown at swipe time.
            let target = pendingDelete
            PanelPrompt(isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), title: "Are you sure?", action: "Delete", destructive: true,
                        style: .actionSheet, anchor: .window) { _ in
                if let target { remove(target) }
            }
        }
        .alert("Import", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(failure ?? "") }
    }

    private var sortMenu: some View {
        Menu {
            Section("Sort") {
                MenuChoice(title: "Filename", symbol: "doc.text", value: .filename, selection: $sort)
                MenuChoice(title: "Newest", symbol: "clock", value: .newest, selection: $sort)
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .font(.system(size: 21)).foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44).glassCircle()
        }
        .tint(Theme.panel.primaryText)
        .menuOrder(.fixed)
        .accessibilityLabel("Sort")
        .accessibilityIdentifier("menu.backups.import.sort")
    }

    private func row(_ file: DiskFile, first: Bool) -> some View {
        let date = file.modified.formatted(date: .numeric, time: .shortened)
        let size = ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)
        return Button {
            guard !app.restoringLibrary else { return }
            do {
                try directory.validate(file)
                select(file)
            } catch { failure = error.localizedDescription }
        } label: {
            HStack(spacing: 16) {
                Image(systemName: "doc.text").font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.panel.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                        .truncationMode(.middle)
                    Text("Modified \(date) • \(size)").font(.system(size: 15)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(height: 68.5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.backups.import.file.\(file.name)")
        .padding(.horizontal, 16)
        .padding(.bottom, 1)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(
            VStack(spacing: 0) {
                if first { Color(uiColor: .opaqueSeparator).frame(height: 1) }
                Spacer(minLength: 0)
                Color(uiColor: .opaqueSeparator).frame(height: 1)
            }
            .padding(.leading, 56)
            .padding(.trailing, 16)
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !Restrictions.preventsDeleting {
                // Only remove the row after confirmation and successful deletion.
                Button { pendingDelete = file } label: {
                    PanelActionLabel("Delete", systemImage: "trash")
                }
                .tint(Theme.status.destructive)
            }
        }
    }

    private func remove(_ file: DiskFile) {
        guard !Restrictions.preventsDeleting, !app.restoringLibrary, files.contains(file) else { return }
        do {
            try directory.remove(file)
            files.removeAll { $0 == file }
        } catch { failure = error.localizedDescription }
    }
}
