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
