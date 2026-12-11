import SwiftUI
import UniformTypeIdentifiers

struct TitleMenu: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @State private var choosingSetlist = false
    @State private var confirmingDelete = false

    var body: some View {
        Menu {
            ControlGroup {
                Button("Info", systemImage: "info.circle") { shell.sheet = .properties(model.score) }
                    .accessibilityIdentifier("menu.scoreOptions.info")
                Button(model.isCurrentPageFlagged ? "Unflag" : "Flag", systemImage: model.isCurrentPageFlagged ? "flag.fill" : "flag") {
                    model.toggleFlag()
                }
                .accessibilityIdentifier("menu.scoreOptions.flag")
                ShareLink(item: app.store.fileURL(for: model.score)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("menu.scoreOptions.share")
            }
            .controlGroupStyle(.palette)

            Section {
                Button("Show In Library", systemImage: "doc.text.magnifyingglass") { showInLibrary() }
                    .accessibilityIdentifier("menu.scoreOptions.showInLibrary")
                Button("Copy", systemImage: "doc.on.doc") { copyFile() }
                    .accessibilityIdentifier("menu.scoreOptions.copy")
            }
            Section {
                Button("Add To Setlist…", systemImage: "text.badge.plus") { choosingSetlist = true }
                    .accessibilityIdentifier("menu.scoreOptions.addToSetlist")
            }
            Section {
                Button("New Tab", systemImage: "plus.square.on.square") { openInNewTab() }
                    .accessibilityIdentifier("menu.scoreOptions.newTab")
                Button("New Window", systemImage: "macwindow.badge.plus") { openInNewTab() }
                    .accessibilityIdentifier("menu.scoreOptions.newWindow")
            }
            Section {
                Menu {
                    Button("Delete Score…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("menu.scoreOptions.deleteScore")
                    Button("Delete Annotations", systemImage: "scribble", role: .destructive) { model.deleteAllAnnotations() }
                        .accessibilityIdentifier("menu.scoreOptions.deleteAnnotations")
                    Button("Close", systemImage: "xmark") { tabs.close(model.id) }
                        .accessibilityIdentifier("menu.scoreOptions.close")
                } label: {
                    Label {
                        Text("Delete…").foregroundStyle(.red)
                    } icon: {
                        Image(systemName: "trash").foregroundStyle(.red)
                    }
                }
                .accessibilityIdentifier("menu.scoreOptions.delete")
            }
        } label: {
            Image(systemName: "chevron.down.circle")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(.primary)
                .frame(width: 44, height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel("Score options")
        .accessibilityIdentifier("toolbar.scoreOptions")
        .sheet(isPresented: $choosingSetlist) { AddToSetlistSheet(score: model.score) }
        .confirmationDialog("Delete \(model.title)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let score = model.score
                Task { await app.delete(score) }
            }
        } message: {
            Text("The PDF and its annotations will be removed from this iPad.")
        }
    }

    private func showInLibrary() {
        shell.scoresMenu.segment = .allScores
        shell.scoresMenu.path = NavigationPath()
        shell.present(.scores)
    }

    private func copyFile() {
        let url = app.store.fileURL(for: model.score)
        guard let provider = NSItemProvider(contentsOf: url) else { return }
        provider.suggestedName = url.lastPathComponent
        UIPasteboard.general.itemProviders = [provider]
    }

    private func openInNewTab() {
        tabs.open(model.score, queue: model.queue, inNewTab: true, startPage: model.currentPage)
    }
}

private struct AddToSetlistSheet: View {
    let score: Score
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    private var setlists: [Setlist] { library.setlists.filter { !$0.isFolder } }

    var body: some View {
        NavigationStack {
            List(setlists) { setlist in
                let count = library.items(in: setlist.id).count
                Button { add(to: setlist) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "music.note.list").foregroundStyle(Color.openScoreAccent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(setlist.title).foregroundStyle(.primary)
                            Text(count == 1 ? "1 Item" : "\(count) Items").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if contains(setlist) { Image(systemName: "checkmark").foregroundStyle(Color.openScoreAccent) }
                    }
                }
                .accessibilityIdentifier("addToSetlist.\(setlist.title)")
            }
            .listStyle(.plain)
            .overlay {
                if setlists.isEmpty {
                    ContentUnavailableView("No Setlists", systemImage: "music.note.list", description: Text("Create a setlist from the Setlists menu."))
                }
            }
            .navigationTitle("Add To Setlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func contains(_ setlist: Setlist) -> Bool {
        library.items(in: setlist.id).contains { $0.scoreID == score.id }
    }

    private func add(to setlist: Setlist) {
        guard let setlistID = setlist.id, let scoreID = score.id else { return }
        let collections = app.collections
        Task {
            try? await collections.append(scoreIDs: [scoreID], to: setlistID)
            dismiss()
        }
    }
}
