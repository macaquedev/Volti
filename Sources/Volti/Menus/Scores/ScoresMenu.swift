import SwiftUI

struct ScoresMenu: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var state = shell.scoresMenu
        NavigationStack(path: $state.path) {
            ScoresRoot()
                .navigationDestination(for: CategoryRoute.self) { route in
                    ScoreListView(
                        title: route.name,
                        scores: library.scoresByTitle.filter { route.segment.values(of: $0).contains(route.name) },
                        onBack: { state.path.removeLast() })
                }
        }
        .tint(Theme.panel.accent)
    }
}

private struct ScoresRoot: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let segment = shell.scoresMenu.segment
        if segment.isCategory {
            CategoryListView(segment: segment)
        } else {
            ScoreListView(
                title: segment.title, scores: library.scoresByTitle,
                recentOnly: segment == .recent, showsSegments: true)
        }
    }
}

private struct CategoryListView: View {
    let segment: ScoresSegment
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var query = ""

    private var rows: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for score in library.scores {
            for value in segment.values(of: score) { counts[value, default: 0] += 1 }
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        @Bindable var state = shell.scoresMenu
        VStack(spacing: 0) {
            SidebarTopBar(identifier: "scores", isEditing: nil) {
                Section("Layout") {
                    Picker("Layout", selection: $state.layout) {
                        Label("List View", systemImage: "line.3.horizontal").tag(ScoreLayout.list)
                        Label("Grid View", systemImage: "square.grid.3x3").tag(ScoreLayout.grid)
                    }
                    .pickerStyle(.inline)
                }
            }
            List {
                VStack(alignment: .leading, spacing: 16) {
                    SidebarTitle(title: segment.title)
                    FindField(text: $query, identifier: "menu.scores.find")
                    IconSegmentBar(items: ScoresSegment.items, selection: $state.segment)
                }
                .padding(.top, 4)
                .padding(.bottom, 10)
                .padding(.trailing, 20)
                .listRowSeparator(.hidden)
                .panelListRow(insetLeading: 20)

                ForEach(rows, id: \.name) { row in
                    Button { state.path.append(CategoryRoute(segment: segment, name: row.name)) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                                Text(row.count == 1 ? "1 Item" : "\(row.count) Items")
                                    .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                            }
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.panel.tertiaryText)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("menu.scores.category.\(row.name)")
                    .panelListRow(insetLeading: 20)
                    .padding(.trailing, 20)
                }
                if rows.isEmpty {
                    Text(emptyText)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.panel.secondaryText)
                        .padding(.vertical, 24)
                        .listRowSeparator(.hidden)
                        .panelListRow(insetLeading: 20)
                }
                Color.clear.frame(height: 72).listRowSeparator(.hidden).panelListRow()
            }
            .darkPanelList()
        }
        .overlay(alignment: .bottom) { ScoresBottomBar() }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var emptyText: String {
        query.isEmpty
            ? "Add \(segment.title.lowercased()) to scores with the \u{24D8} button."
            : "No results for \u{201C}\(query)\u{201D}"
    }
}
