import SwiftUI

struct ScoresMenu: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        @Bindable var state = shell.scoresMenu
        NavigationStack(path: $state.path) {
            ScoresRoot()
                .navigationDestination(for: CategoryRoute.self) { CategoryScoresView(route: $0) }
        }
    }
}

private struct ScoresRoot: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var state = shell.scoresMenu
        Group {
            switch state.segment {
            case .allScores:
                ScoreListView(scores: library.scoresByTitle)
            case .recent:
                ScoreListView(scores: library.scoresByTitle, fixedSort: .recentlyOpened)
            case .composers:
                CategoryListView(segment: .composers)
            case .genres, .labels, .tags:
                CategoryListView(segment: state.segment)
            }
        }
        .navigationTitle(state.segment.title)
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .top, spacing: 0) {
            IconSegmentBar(items: ScoresSegment.items, selection: $state.segment)
        }
    }
}

private struct CategoryScoresView: View {
    let route: CategoryRoute
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ScoreListView(scores: library.scoresByTitle.filter { $0.composer == route.name })
            .navigationTitle(route.name)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CategoryListView: View {
    let segment: ScoresSegment
    @Environment(LibraryModel.self) private var library
    @State private var query = ""

    private var rows: [(name: String, count: Int)] {
        guard segment == .composers else { return [] }
        let counts = Dictionary(grouping: library.scores.compactMap(\.composer).filter { !$0.isEmpty }, by: { $0 })
            .mapValues(\.count)
        return counts
            .map { (name: $0.key, count: $0.value) }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            ForEach(rows, id: \.name) { row in
                NavigationLink(value: CategoryRoute(segment: segment, name: row.name)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name)
                        Text("\(row.count) \(row.count == 1 ? "item" : "items")")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("menu.scores.category.\(row.name)")
            }
        }
        .listStyle(.plain)
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    "No \(segment.title)", systemImage: segment.symbol,
                    description: Text(segment == .composers
                        ? "Composers appear here when scores have one in their Properties."
                        : "\(segment.title) can be assigned in a score's Properties once metadata editing arrives."))
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Find")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Image(systemName: "ellipsis.circle").foregroundStyle(.tertiary) }
        }
    }
}
