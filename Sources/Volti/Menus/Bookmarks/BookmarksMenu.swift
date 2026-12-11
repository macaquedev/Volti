import SwiftUI

struct BookmarksMenu: View {
    var body: some View {
        NavigationStack { BookmarksRoot() }
    }
}

private struct BookmarksRoot: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs

    var body: some View {
        @Bindable var state = shell.bookmarksMenu
        Group {
            if let model = tabs.active {
                switch state.segment {
                case .bookmarks: BookmarkListView(model: model)
                case .flags: FlagsListView()
                case .toc: TocListView(model: model)
                }
            } else {
                ContentUnavailableView("No Score Open", systemImage: "book", description: Text("Open a score to see its bookmarks."))
            }
        }
        .navigationTitle(state.segment.title)
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .top, spacing: 0) {
            IconSegmentBar(items: BookmarksSegment.items, selection: $state.segment)
        }
    }
}

private struct BookmarkListView: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @State private var editMode: EditMode = .inactive
    @State private var query = ""
    @State private var editor: BookmarkDraft?
    @State private var comingSoon: String?

    private var bookmarks: [PageBookmark] {
        let all = library.bookmarks(for: model.score.id)
        return query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            ForEach(bookmarks) { bookmark in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bookmark.title)
                        Text(bookmark.pageDescription).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { editor = BookmarkDraft(bookmark: bookmark) } label: {
                        Image(systemName: bookmark.isItem ? "bookmark.circle" : "location.circle").font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Edit bookmark")
                    .accessibilityIdentifier("menu.bookmarks.edit")
                }
                .contentShape(Rectangle())
                .modifier(OpenOnTap(isEnabled: !editMode.isEditing) { model.jump(bookmark.startPage) })
                .accessibilityIdentifier("menu.bookmarks.row.\(bookmark.title)")
            }
            .onDelete { offsets in
                let ids = offsets.compactMap { bookmarks[$0].id }
                let collections = app.collections
                Task { try? await collections.deleteBookmarks(ids: ids) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "book", description: Text("Tap + to bookmark a page or a range of pages."))
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find")
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Indexes", systemImage: "tablecells") { comingSoon = "Indexes" }
                    .accessibilityIdentifier("menu.bookmarks.indexes")
                Button("New Bookmark", systemImage: "plus") { editor = BookmarkDraft(page: model.currentPage, title: model.title) }
                    .accessibilityIdentifier("menu.bookmarks.new")
                EditModeButton(editMode: $editMode)
            }
        }
        .comingSoonAlert($comingSoon)
        .sheet(item: $editor) { BookmarkEditor(model: model, draft: $0) }
    }
}

private struct FlagsListView: View {
    var body: some View {
        ContentUnavailableView("No Flags", systemImage: "flag", description: Text("Flag pages as you play to find them again quickly. Flagging is coming soon."))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Image(systemName: "flag").foregroundStyle(.tertiary)
                    Image(systemName: "trash").foregroundStyle(.tertiary)
                }
            }
    }
}

private struct TocListView: View {
    let model: ReaderModel
    @Environment(AppModel.self) private var app
    @State private var entries: [TocEntry] = []
    @State private var isLoaded = false

    var body: some View {
        List(entries) { entry in
            HStack {
                Text(entry.label).padding(.leading, CGFloat(entry.depth) * 16)
                Spacer()
                Text("\(entry.page + 1)").foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
            .onTapGesture { model.jump(entry.page) }
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("menu.bookmarks.toc.\(entry.page + 1)")
        }
        .listStyle(.plain)
        .overlay {
            if isLoaded && entries.isEmpty {
                ContentUnavailableView("No Table of Contents", systemImage: "list.bullet.rectangle", description: Text("This PDF has no outline."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Import as Bookmarks", systemImage: "square.and.arrow.down") { importAsBookmarks() }
                    .disabled(entries.isEmpty)
                    .accessibilityIdentifier("menu.bookmarks.importToc")
            }
        }
        .task(id: model.score.id) {
            entries = await TableOfContents.load(url: app.store.fileURL(for: model.score))
            isLoaded = true
        }
    }

    private func importAsBookmarks() {
        guard let scoreID = model.score.id else { return }
        let collections = app.collections
        let batch = entries
        Task { for entry in batch { try? await collections.addBookmark(scoreID: scoreID, title: entry.label, startPage: entry.page, endPage: nil) } }
    }
}
