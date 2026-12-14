import SwiftUI
import UniformTypeIdentifiers

struct TitleMenu: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    var mode = Mode.button

    enum Mode { case button, overlay }

    var body: some View {
        switch mode {
        case .button: button
        case .overlay: overlay
        }
    }

    private var overlay: some View {
        GeometryReader { proxy in
            let anchor = shell.titleMenuAnchor
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { shell.showsScoreOptions = false }
                panel
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 20, y: 6)
                    .offset(x: anchor.maxX + 5 - 236 - proxy.frame(in: .global).minX,
                            y: anchor.minY - 8 - proxy.frame(in: .global).minY)
            }
        }
        .transition(.opacity)
    }

    private var button: some View {
        Button { shell.showsScoreOptions = true } label: {
            Image(systemName: "chevron.down.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.chrome.text)
                .frame(width: 44, height: TitleBarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Score options")
        .accessibilityIdentifier("toolbar.scoreOptions")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { shell.titleMenuAnchor = $0 }
        .sheet(isPresented: Bindable(shell).choosingSetlist) { AddToSetlistSheet(score: model.score) }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { presentAfterDismiss { shell.sheet = .properties(model.score) } } label: { paletteIcon("info.circle") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Info")
                    .accessibilityIdentifier("menu.scoreOptions.info")
                paletteButton(model.isCurrentPageFlagged ? "Unflag" : "Flag",
                              symbol: model.isCurrentPageFlagged ? "flag.fill" : "flag",
                              id: "menu.scoreOptions.flag") { model.toggleFlag() }
                ShareLink(item: app.store.fileURL(for: model.score)) {
                    paletteIcon("square.and.arrow.up")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("menu.scoreOptions.share")
            }
            .frame(height: 44)
            TitleMenuDivider()
            TitleMenuRow(title: "Show In Library", symbol: "doc.text.magnifyingglass", id: "menu.scoreOptions.showInLibrary") {
                run(showInLibrary)
            }
            TitleMenuRow(title: "Copy", symbol: "doc.on.doc", id: "menu.scoreOptions.copy") { run(copyFile) }
            TitleMenuDivider()
            if let recent = recentSetlist {
                TitleMenuRow(title: "Add To “\(recent.title)”", symbol: "text.badge.checkmark", id: "menu.scoreOptions.addToRecent") {
                    run { addToRecent(recent) }
                }
            }
            TitleMenuRow(title: "Add To Setlist…", symbol: "text.badge.plus", id: "menu.scoreOptions.addToSetlist") {
                presentAfterDismiss { shell.choosingSetlist = true }
            }
            TitleMenuDivider()
            TitleMenuRow(title: "New Tab", symbol: "plus.square.on.square", id: "menu.scoreOptions.newTab") { run(openInNewTab) }
            TitleMenuRow(title: "New Window", symbol: "macwindow.badge.plus", id: "menu.scoreOptions.newWindow") { run(openInNewTab) }
            TitleMenuDivider()
            deleteMenu
        }
        .padding(.vertical, 6)
        .frame(width: 236)
    }

    private var recentSetlist: Setlist? {
        let id = Int64(UserDefaults.standard.integer(forKey: Self.recentSetlistKey))
        return library.setlists.first { $0.id == id && !$0.isFolder }
    }

    static let recentSetlistKey = "titleMenu.recentSetlistID"

    private func addToRecent(_ setlist: Setlist) {
        guard let setlistID = setlist.id, let scoreID = model.score.id else { return }
        let collections = app.collections
        Task { try? await collections.append(scoreIDs: [scoreID], to: setlistID) }
    }

    private var deleteMenu: some View {
        Menu {
            Button("Delete", systemImage: "trash", role: .destructive) {
                let score = model.score
                run { Task { await app.delete(score) } }
            }
            .accessibilityIdentifier("menu.scoreOptions.deleteScore")
            Button("Cancel", systemImage: "trash.slash") {}
                .accessibilityIdentifier("menu.scoreOptions.cancelDelete")
        } label: {
            TitleMenuRowLabel(title: "Delete…", symbol: "trash", tint: Theme.status.destructive, showsChevron: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.scoreOptions.delete")
    }

    private func paletteButton(_ label: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button { run(action) } label: { paletteIcon(symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private func paletteIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17))
            .foregroundStyle(Theme.chrome.text)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func run(_ action: @escaping () -> Void) {
        shell.showsScoreOptions = false
        action()
    }

    private func presentAfterDismiss(_ action: @escaping () -> Void) {
        shell.showsScoreOptions = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            action()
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

private struct TitleMenuRow: View {
    let title: String
    let symbol: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { TitleMenuRowLabel(title: title, symbol: symbol) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }
}

private struct TitleMenuRowLabel: View {
    let title: String
    let symbol: String
    var tint: Color = Theme.chrome.text
    var showsChevron = false

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .frame(width: 22)
                .padding(.trailing, 10)
            Text(title).font(.system(size: 17))
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.chrome.text)
            }
        }
        .foregroundStyle(tint)
        .padding(.leading, 20)
        .padding(.trailing, 18)
        .frame(height: 38)
        .contentShape(Rectangle())
    }
}

private struct TitleMenuDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.chrome.divider)
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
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
                        Image(systemName: "music.note.list").foregroundStyle(Theme.chrome.accent).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(setlist.title).foregroundStyle(Theme.chrome.text)
                            Text(count == 1 ? "1 Item" : "\(count) Items").font(.footnote).foregroundStyle(Theme.chrome.secondaryText)
                        }
                        Spacer()
                        if contains(setlist) { Image(systemName: "checkmark").foregroundStyle(Theme.chrome.accent) }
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
            UserDefaults.standard.set(Int(setlistID), forKey: TitleMenu.recentSetlistKey)
            dismiss()
        }
    }
}
