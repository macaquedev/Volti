import SwiftUI

struct BookmarkIndexesButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs
    @State private var target: Score?

    private var document: Score? { tabs.active.flatMap { library.document(for: $0.score) } }

    var body: some View {
        GlassIcon(symbol: "tablecells.badge.ellipsis", label: "Indexes", identifier: "menu.bookmarks.indexes") {
            target = document
        }
        .disabled(document == nil)
        .fullScreenCover(item: $target) { document in
            BookmarkIndexes(document: document).panelOverlay()
        }
    }
}

private struct BookmarkIndexes: View {
    let document: Score
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var sections: [BookmarkIndexDirectory.Group] = []
    @State private var selected: DiskFile?
    @State private var failure: String?

    private var canDelete: Bool { editing && !Restrictions.preventsDeleting }
    private var indexes: BookmarkIndexDirectory { BookmarkIndexDirectory(directory: app.store.documentsURL) }

    var body: some View {
        CenteredCard(width: 936, height: 1302) {
            NavigationStack {
                VStack(spacing: 0) {
                    CardHeader(title: "", topInset: 10, horizontalInset: 10, height: 68) {
                        GlassCircleButton(symbol: "xmark", label: "Close", identifier: "menu.bookmarks.indexes.close", size: 44) {
                            dismiss()
                        }
                    } trailing: {
                        if editing {
                            FilledCheckButton(label: "Done") { editing = false }
                        } else {
                            Button { editing = true } label: {
                                Text("Edit")
                                    .fontWeight(.medium)
                                    .foregroundStyle(Theme.panel.primaryText)
                                    .padding(.horizontal, 16)
                                    .frame(height: 44)
                                    .glassCapsule()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    SidebarTitle(title: "Indexes").padding(.horizontal, 16)
                    ScrollViewReader { proxy in
                        files.overlay(alignment: .trailing) {
                            if sections.count > 1 {
                                AlphabetIndexStrip(letters: sections.map(\.id), letterHeight: 25, fontSize: 11) {
                                    proxy.scrollTo($0, anchor: .top)
                                }
                                .padding(.trailing, 4)
                                .padding(.top, 6)
                            }
                        }
                    }
                }
                .animation(Motion.editToggle, value: editing)
                .cardPage(background: sections.isEmpty ? Theme.panel.card : Theme.panel.group)
                .navigationDestination(isPresented: Binding(
                    get: { selected != nil }, set: { if !$0 { selected = nil } }
                )) {
                    if let selected {
                        BookmarkIndexEditor(file: selected, document: document, close: { dismiss() })
                    }
                }
            }
        }
        .task {
            let directory = indexes
            do {
                let rows = try await Task.detached { try directory.list() }.value
                if !Task.isCancelled { sections = rows }
            } catch { failure = error.localizedDescription }
        }
        .ignoresSafeArea(.container)
        .background(Theme.panel.scrim.ignoresSafeArea())
        .alert("Indexes", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(failure ?? "") }
    }

    private var files: some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.files, id: \.url) { file in
                        Button { open(file) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text").font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(Theme.panel.accent).frame(width: 24)
                                Text(file.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.panel.tertiaryText)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 48)
                        // The native minus adds 44 points, while the document moves 36.
                        .panelListRow(insetLeading: canDelete ? 12 : 20, highlight: Theme.panel.group)
                        .listRowSeparator(.hidden)
                        .deleteDisabled(!canDelete)
                    }
                    .onDelete { offsets in
                        guard offsets.count == 1, let index = offsets.first, section.files.indices.contains(index) else { return }
                        remove(section.files[index])
                    }
                } header: {
                    PanelSectionHeader(title: section.id, size: 17)
                        .frame(height: 44)
                        .panelSectionHeader(leading: 18, background: Theme.panel.group)
                }
                .id(section.id)
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(10)
        .contentMargins(.top, 7, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 44)
        .padding(.leading, 14)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(editing ? .active : .inactive))
    }

    private func open(_ file: DiskFile) {
        guard !editing, !app.restoringLibrary else { return }
        do {
            try indexes.validate(file)
            selected = file
        } catch { failure = error.localizedDescription }
    }

    private func remove(_ file: DiskFile) {
        guard canDelete, !app.restoringLibrary else { return }
        do {
            try indexes.remove(file)
            sections = sections.compactMap { group in
                let remaining = group.files.filter { $0 != file }
                return remaining.isEmpty ? nil : BookmarkIndexDirectory.Group(id: group.id, files: remaining)
            }
        } catch { failure = error.localizedDescription }
    }
}
