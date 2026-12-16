import SwiftUI

/// forScore's setlist Filters card: a list of rules, and a New Filter page that builds one.
struct SetlistFiltersCard: View {
    enum Target { case scores, setlistContents }

    let target: Target
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var draft = SetlistContentFilter()
    @State private var building: FilterClause?
    @State private var category = FilterCategory.composers
    @State private var chosen = Set<String>()
    @State private var rule = FilterRule.contains

    var body: some View {
        VStack(spacing: 0) {
            if building == nil { listPage } else { builderPage }
        }
        .cardPage()
        .onAppear { draft = target == .scores ? shell.panels.scoreFilter.rules : shell.setlistsMenu.contentFilter }
    }

    private var listPage: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Filters") {
                CircleIconButton(symbol: "xmark", label: "Cancel", fill: Theme.panel.floatingControl) { shell.dismissPanel() }
                    .accessibilityIdentifier("menu.setlistFilters.cancel")
            } trailing: {
                FilledCheckButton(label: "Apply") {
                    switch target {
                    case .scores:
                        shell.panels.scoreFilter = ScoreFilter(rules: draft, setlistTitlesByScore: library.setlistTitlesByScore())
                    case .setlistContents:
                        shell.setlistsMenu.contentFilter = draft
                    }
                    shell.dismissPanel()
                }
                .accessibilityIdentifier("menu.setlistFilters.apply")
            }
            SettingsScroll {
                SettingsGroup(header: "Filters", tint: Theme.panel.accent) {
                    ForEach(draft.clauses) { clause in clauseRow(clause) }
                    Button { startBuilding(FilterClause(category: .composers, values: [], rule: .contains)) } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.panel.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add Filter")
                    .accessibilityIdentifier("menu.setlistFilters.add")
                }
                SettingsGroup(header: "Recent", tint: Theme.panel.accent) { EmptyView() }
            }
        }
    }

    private func clauseRow(_ clause: FilterClause) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(clause.category.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Text("\(Text(clause.rule.rawValue + ":").foregroundStyle(Theme.panel.accent)) \(clause.summary)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button("Edit", systemImage: "pencil") { startBuilding(clause) }
                Button("Delete", systemImage: "trash", role: .destructive) { draft.clauses.removeAll { $0.id == clause.id } }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.panel.mutedIcon)
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
        .accessibilityIdentifier("menu.setlistFilters.row.\(clause.category.rawValue)")
    }

    private func startBuilding(_ clause: FilterClause) {
        building = clause
        category = clause.category
        chosen = clause.values
        rule = clause.rule
    }

    private var builderPage: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 0) {
                    Text("New Filter").font(.system(size: 15, weight: .semibold))
                    Text(category.title).font(.system(size: 11)).foregroundStyle(Theme.panel.secondaryText)
                }
                .foregroundStyle(Theme.panel.primaryText)
                .padding(.trailing, 150)
                HStack(spacing: 12) {
                    CircleIconButton(symbol: "xmark", label: "Cancel", fill: Theme.panel.floatingControl) { building = nil }
                        .accessibilityIdentifier("menu.setlistFilters.builder.cancel")
                    Spacer()
                    Menu {
                        Section("Selection") {
                            Button("Select All", systemImage: "checkmark.circle") { chosen = Set(entries.map(\.name)) }
                            Button("Select None", systemImage: "circle") { chosen = [] }
                                .disabled(chosen.isEmpty)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.panel.primaryText)
                            .frame(width: 44, height: 44)
                            .background(Theme.panel.floatingControl, in: Circle())
                    }
                    FilledCheckButton(label: "Add Filter") { commit() }
                        .accessibilityIdentifier("menu.setlistFilters.builder.apply")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .frame(height: 76, alignment: .top)
            IconSegmentBar(items: FilterCategory.allCases.map(\.segment), selection: $category)
                .padding(.horizontal, 16)
                .onChange(of: category) { chosen = [] }
            List {
                ForEach(entries, id: \.name) { entry in
                    Button {
                        chosen.formSymmetricDifference([entry.name])
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                                Text("\(entry.count) \(entry.count == 1 ? "Item" : "Items")")
                                    .font(.system(size: 14)).foregroundStyle(Theme.panel.secondaryText)
                            }
                            Spacer()
                            if chosen.contains(entry.name) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            VStack(spacing: 2) {
                Text("Matching Rule:").font(.system(size: 11)).foregroundStyle(Theme.panel.secondaryText)
                Button { rule = rule == .contains ? .not : .contains } label: {
                    Text(rule.rawValue).font(.system(size: 11)).foregroundStyle(Theme.panel.accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("menu.setlistFilters.rule")
            }
            .padding(.bottom, 14)
        }
    }

    private var entries: [(name: String, count: Int)] {
        let membership = library.setlistTitlesByScore()
        var counts: [String: Int] = [:]
        for score in library.scores {
            let held = SetlistContentFilter.values(of: score, in: category, setlistTitles: membership[score.id ?? 0] ?? [])
            if held.isEmpty { counts[category.emptyName, default: 0] += 1 }
            for value in held { counts[value, default: 0] += 1 }
        }
        return counts.map { (name: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.name == category.emptyName { return true }
                if rhs.name == category.emptyName { return false }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    private func commit() {
        guard var clause = building, !chosen.isEmpty else { building = nil; return }
        clause.category = category
        clause.values = chosen
        clause.rule = rule
        if let index = draft.clauses.firstIndex(where: { $0.id == clause.id }) {
            draft.clauses[index] = clause
        } else {
            draft.clauses.append(clause)
        }
        building = nil
    }
}
