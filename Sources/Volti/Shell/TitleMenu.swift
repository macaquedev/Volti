import SwiftUI

struct TitleMenu: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        Menu {
            Button("Properties", systemImage: "info.circle") { shell.sheet = .properties(model.score) }
                .accessibilityIdentifier("menu.scoreOptions.properties")
            Button("Add Bookmark Here", systemImage: "bookmark") { addBookmark() }
                .accessibilityIdentifier("menu.scoreOptions.addBookmark")
            Menu("Add to Setlist", systemImage: "music.note.list") {
                ForEach(library.setlists.filter { !$0.isFolder }) { setlist in
                    Button(setlist.title) { add(to: setlist) }
                }
            }
            ShareLink(item: app.store.fileURL(for: model.score))
            Divider()
            Button("Open in New Tab", systemImage: "plus.square.on.square") {
                tabs.open(model.score, queue: model.queue, inNewTab: true, startPage: model.currentPage)
            }
            .accessibilityIdentifier("menu.scoreOptions.newTab")
            Button("Close", systemImage: "xmark", role: .destructive) { tabs.close(model.id) }
                .accessibilityIdentifier("menu.scoreOptions.close")
        } label: {
            Image(systemName: "chevron.down.circle").font(.system(size: 18)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Score options")
        .accessibilityIdentifier("toolbar.scoreOptions")
    }

    private func addBookmark() {
        guard let id = model.score.id else { return }
        let collections = app.collections
        let page = model.currentPage
        let title = "\(model.score.title), p. \(page + 1)"
        Task { try? await collections.addBookmark(scoreID: id, title: title, startPage: page, endPage: nil) }
    }

    private func add(to setlist: Setlist) {
        guard let setlistID = setlist.id, let scoreID = model.score.id else { return }
        let collections = app.collections
        Task { try? await collections.append(scoreIDs: [scoreID], to: setlistID) }
    }
}
