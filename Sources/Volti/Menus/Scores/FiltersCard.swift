import SwiftUI

/// Narrows the Scores list by metadata; categories combine with AND, values within one with OR.
struct FiltersCard: View {
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @State private var filter = ScoreFilter()
    @State private var expanded: ScoresSegment?

    private let categories: [ScoresSegment] = [.composers, .genres, .tags, .labels]

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "Filters") {
                PillTextButton(title: "Clear", isEnabled: filter.isActive) { filter = ScoreFilter() }
                    .accessibilityIdentifier("menu.filters.clear")
            } trailing: {
                FilledCheckButton(label: "Apply") {
                    shell.panels.scoreFilter = filter
                    shell.dismissPanel()
                }
                .accessibilityIdentifier("menu.filters.apply")
            }
            SettingsScroll {
                SettingsGroup(header: "Metadata", tint: Theme.panel.accent) {
                    ForEach(categories, id: \.self) { category in categoryRow(category) }
                }
                SettingsGroup(header: "Rating", tint: Theme.panel.accent) {
                    HStack {
                        Text("At least").font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                        Spacer()
                        ForEach(1...5, id: \.self) { level in
                            Button { filter.minimumRating = filter.minimumRating == level ? 0 : level } label: {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(level <= filter.minimumRating ? Theme.panel.accent : Theme.panel.inactiveGlyph)
                                    .frame(width: 32, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(level) stars")
                        }
                    }
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("menu.filters.rating")
                }
                SettingsGroup(header: "Difficulty", tint: Theme.panel.accent) {
                    ForEach(1...3, id: \.self) { level in
                        checkRow(String(repeating: "\u{25CF}", count: level) + " " + ["Easy", "Medium", "Hard"][level - 1],
                                 isOn: filter.difficulties.contains(level)) {
                            filter.difficulties.formSymmetricDifference([level])
                        }
                    }
                }
                SettingsGroup(header: "Key", tint: Theme.panel.accent) {
                    let keys = usedKeys
                    if keys.isEmpty {
                        SettingsTextRow(text: "No scores have a key set.")
                    }
                    ForEach(keys, id: \.self) { key in
                        checkRow(key, isOn: filter.keys.contains(key)) { filter.keys.formSymmetricDifference([key]) }
                    }
                }
            }
        }
        .cardPage()
        .onAppear { filter = shell.panels.scoreFilter }
    }

    private var usedKeys: [String] {
        let present = Set(library.scores.compactMap(\.musicalKey))
        return MusicalKeys.all.filter(present.contains)
    }

    private func selection(for category: ScoresSegment) -> Binding<Set<String>> {
        switch category {
        case .composers: $filter.composers
        case .genres: $filter.genres
        case .tags: $filter.tags
        default: $filter.labels
        }
    }

    @ViewBuilder
    private func categoryRow(_ category: ScoresSegment) -> some View {
        let chosen = selection(for: category)
        let isOpen = expanded == category
        VStack(spacing: 0) {
            Button { withAnimation(Motion.disclosure) { expanded = isOpen ? nil : category } } label: {
                HStack(spacing: 15) {
                    Image(systemName: category.symbol).font(.system(size: 20)).foregroundStyle(Theme.panel.accent).frame(width: 28)
                    Text(category.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                    Spacer()
                    Text(chosen.wrappedValue.isEmpty ? "Any" : chosen.wrappedValue.sorted().joined(separator: ", "))
                        .font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText).lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.panel.mutedIcon)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, 20)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.filters.\(category.rawValue)")
            if isOpen {
                let values = Array(Set(library.scores.flatMap(category.values(of:)))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                if values.isEmpty {
                    Text("No \(category.title.lowercased()) in your library.")
                        .font(.system(size: 15)).foregroundStyle(Theme.panel.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 63).padding(.vertical, 10)
                }
                ForEach(values, id: \.self) { value in
                    checkRow(value, isOn: chosen.wrappedValue.contains(value), inset: 63) {
                        chosen.wrappedValue.formSymmetricDifference([value])
                    }
                }
            }
        }
    }

    private func checkRow(_ title: String, isOn: Bool, inset: CGFloat = 20, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.panel.accent)
                }
            }
            .padding(.leading, inset)
            .padding(.trailing, 20)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
