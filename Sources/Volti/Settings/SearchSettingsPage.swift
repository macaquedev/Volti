import SwiftUI

struct SearchSettingsPage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(SearchCategory.bookmarkTextKey) private var bookmarkTextSearch = false
    @AppStorage(SearchCategory.orderKey) private var order = ""
    @State private var count = ""
    @State private var enteringCount = false

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Recently Played") {
                Button {
                    count = ""
                    enteringCount = true
                } label: {
                    HStack {
                        SettingsLabel(title: "Show recent items")
                        Spacer()
                        Text(String(settings.showRecentItems))
                            .foregroundStyle(Theme.panel.secondaryText)
                    }
                    .modifier(SettingsRowFrame(hasIcon: false))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.Show recent items")
                .alert("Recently Played", isPresented: $enteringCount) {
                    TextField(String(settings.showRecentItems), text: $count)
                        .keyboardType(.numberPad)
                        .onSubmit(setCount)
                    Button("Cancel", role: .cancel) {}
                    Button("Set", action: setCount)
                } message: {
                    Text("Show recent items")
                }
            }
            SettingsGroup(header: "Search Results") {
                let categories = SearchCategory.ordered(order)
                SettingsOrderList(items: categories, showsHandles: true) { reordered in
                    order = reordered.map(\.rawValue).joined(separator: ",")
                } row: { category in
                    SearchCategoryToggle(category: category)
                        .padding(.leading, 20)
                        .padding(.trailing, 11)
                }
                .padding(.trailing, 12)
            }
            SettingsGroup(header: "Bookmarks") {
                SettingsToggleRow(title: "Search PDF text for title", isOn: $bookmarkTextSearch)
            }
        }
    }

    private func setCount() {
        if let value = Int(count), value >= 0 { settings.showRecentItems = value }
        enteringCount = false
    }
}

private struct SearchCategoryToggle: View {
    let category: SearchCategory
    @AppStorage private var included: Bool
    @Environment(\.settingsTint) private var tint

    init(category: SearchCategory) {
        self.category = category
        _included = AppStorage(wrappedValue: true, category.storageKey)
    }

    var body: some View {
        Toggle(isOn: $included) { SettingsLabel(title: category.title) }
            .tint(tint)
            .accessibilityIdentifier("settings.search.\(category.id)")
    }
}
