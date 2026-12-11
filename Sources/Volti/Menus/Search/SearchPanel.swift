import SwiftUI

struct SearchPanel: View {
    @Environment(ShellModel.self) private var shell
    @State private var query = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find", text: $query)
                        .focused($isFocused)
                        .accessibilityIdentifier("menu.search.field")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).foregroundStyle(.secondary)
                            .accessibilityIdentifier("menu.search.clear")
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16).padding(.vertical, 8)
                SearchResultsList(query: query)
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SearchSettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Search settings")
                        .accessibilityIdentifier("menu.search.settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { shell.dismissMenu() }.labelStyle(.iconOnly)
                        .accessibilityIdentifier("menu.search.close")
                }
            }
            .onAppear { isFocused = true }
        }
    }
}

private struct SearchResultsList: View {
    let query: String
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ text: String?) -> Bool { text?.localizedCaseInsensitiveContains(trimmed) ?? false }

    private var items: [Score] { library.scoresByTitle.filter { matches($0.title) || matches($0.composer) } }

    private var composers: [String] {
        Set(library.scores.compactMap(\.composer)).filter { matches($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var setlists: [Setlist] { library.setlists.filter { !$0.isFolder && matches($0.title) } }
    private var bookmarks: [PageBookmark] { library.bookmarks.filter { matches($0.title) } }

    private var actions: [SearchAction] {
        SearchAction.all.filter { matches($0.title) }
    }

    private var recent: [Score] {
        Array(library.scores.filter { $0.lastOpenedAt != nil }
            .sorted { ($0.lastOpenedAt ?? .distantPast) > ($1.lastOpenedAt ?? .distantPast) }
            .prefix(settings.showRecentItems))
    }

    var body: some View {
        List {
            if trimmed.isEmpty {
                if !recent.isEmpty {
                    Section("Recently Played") { ForEach(recent) { scoreRow($0, queue: recent) } }
                }
                Section("Scores") { ForEach(library.scoresByTitle) { scoreRow($0, queue: library.scoresByTitle) } }
            } else {
                if !items.isEmpty { Section("Items") { ForEach(items) { scoreRow($0, queue: items) } } }
                if !composers.isEmpty {
                    Section("Composers") {
                        ForEach(composers, id: \.self) { composer in
                            Label(composer, systemImage: "person.crop.rectangle")
                                .contentShape(Rectangle())
                                .onTapGesture { showComposer(composer) }
                        }
                    }
                }
                if !setlists.isEmpty {
                    Section("Setlists") {
                        ForEach(setlists) { setlist in
                            Label(setlist.title, systemImage: "music.note.list")
                                .contentShape(Rectangle())
                                .onTapGesture { showSetlist(setlist) }
                        }
                    }
                }
                if !actions.isEmpty {
                    Section("Actions") {
                        ForEach(actions) { action in
                            Label(action.title, systemImage: action.symbol)
                                .contentShape(Rectangle())
                                .onTapGesture { perform(action) }
                        }
                    }
                }
                if !bookmarks.isEmpty {
                    Section("Bookmarks") {
                        ForEach(bookmarks) { bookmark in
                            VStack(alignment: .leading) {
                                Text(bookmark.title)
                                Text(library.score(id: bookmark.scoreID)?.title ?? "").font(.footnote).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { open(bookmark) }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !trimmed.isEmpty && items.isEmpty && composers.isEmpty && setlists.isEmpty && actions.isEmpty && bookmarks.isEmpty {
                ContentUnavailableView.search(text: trimmed)
            }
        }
    }

    private func scoreRow(_ score: Score, queue: [Score]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(score.title).lineLimit(1)
            if let composer = score.composer, !composer.isEmpty {
                Text(composer).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { app.open(score, queue: queue) }
    }

    private func showComposer(_ composer: String) {
        shell.scoresMenu.segment = .composers
        shell.scoresMenu.path = .init([CategoryRoute(segment: .composers, name: composer)])
        shell.present(.scores)
    }

    private func showSetlist(_ setlist: Setlist) {
        shell.setlistsMenu.path = .init([SetlistRoute(id: setlist.id ?? 0)])
        shell.present(.setlists)
    }

    private func open(_ bookmark: PageBookmark) {
        guard let score = library.score(id: bookmark.scoreID) else { return }
        app.tabs.open(score, queue: library.scoresByTitle, startPage: bookmark.startPage)
        shell.dismissMenu()
    }

    private func perform(_ action: SearchAction) {
        shell.dismissMenu()
        switch action {
        case .displayOptions: shell.showsDisplayOptions = true
        case .import: shell.showingImporter = true
        case .scores: shell.present(.scores)
        case .settings: shell.present(.tools)
        }
    }
}

private enum SearchAction: String, CaseIterable, Identifiable {
    case displayOptions, `import`, scores, settings

    var id: String { rawValue }

    static var all: [SearchAction] { allCases }

    var title: String {
        switch self {
        case .displayOptions: "Display Options"
        case .import: "Import"
        case .scores: "Scores"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .displayOptions: "circle.grid.3x3"
        case .import: "square.and.arrow.down"
        case .scores: "music.note"
        case .settings: "switch.2"
        }
    }
}

private struct SearchSettingsView: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Recent Items") {
                Stepper("Show recent items: \(settings.showRecentItems)", value: $settings.showRecentItems, in: 0...20)
            }
            Section("Search Results") {
                ForEach(["Items", "Text", "Composers", "Genres", "Tags", "Labels", "Setlists", "Actions", "Bookmarks"], id: \.self) { type in
                    Toggle(type, isOn: .constant(true)).disabled(true)
                }
            }
            Section("Bookmarks") {
                Toggle("Suggest page numbers from PDF text", isOn: .constant(false)).disabled(true)
            }
        }
        .navigationTitle("Search Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
