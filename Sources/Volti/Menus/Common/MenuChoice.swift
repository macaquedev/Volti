import SwiftUI

/// A checkmarked option in a pull-down menu; unlike an inline Picker it keeps its Section header visible.
struct MenuChoice<Value: Hashable>: View {
    let title: String
    let symbol: String
    let value: Value
    @Binding var selection: Value

    var body: some View {
        Toggle(isOn: Binding(get: { selection == value }, set: { if $0 { selection = value } })) {
            Label(title, systemImage: symbol)
        }
    }
}

/// Use the same ordering, checkmarks and section title in each score picker.
protocol ScoreSortChoice: Hashable, Identifiable {
    var title: String { get }
    var symbol: String { get }
    func choices(in available: Set<ScoreSort>) -> [Self]
}

extension ScoreSort: ScoreSortChoice {}
extension SetlistItemSort: ScoreSortChoice {}

struct ScoreSortingSection<Choice: ScoreSortChoice>: View {
    @Environment(LibraryModel.self) private var library
    @Binding var selection: Choice

    var body: some View {
        Section("Sorting") {
            ForEach(selection.choices(in: library.scoreSorts)) { option in
                MenuChoice(title: option.title, symbol: option.symbol, value: option, selection: $selection)
            }
        }
    }
}

struct FiltersMenuSection: View {
    let isActive: Bool
    let identifier: String
    let open: () -> Void
    let reset: () -> Void

    var body: some View {
        Section("Filters") {
            Button(isActive ? "Edit" : "Filters",
                   systemImage: isActive ? "ellipsis" : "line.3.horizontal.decrease.circle", action: open)
                .accessibilityIdentifier(identifier)
            if isActive {
                Button("Reset", systemImage: "xmark.square", role: .destructive, action: reset)
            }
        }
    }
}

struct LayoutMenuSection: View {
    @Binding var selection: ScoreLayout

    var body: some View {
        Section("Layout") {
            MenuChoice(title: "List View", symbol: "line.3.horizontal", value: .list, selection: $selection)
            MenuChoice(title: "Grid View", symbol: "square.grid.3x3", value: .grid, selection: $selection)
        }
    }
}
