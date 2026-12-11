import SwiftUI

struct PlaceholderToggleRow: View {
    let title: String
    let key: String
    @AppStorage private var isOn: Bool

    init(title: String, key: String, defaultValue: Bool = false) {
        self.title = title
        self.key = key
        _isOn = AppStorage(wrappedValue: defaultValue, "setting.\(key)")
    }

    var body: some View { Toggle(title, isOn: $isOn) }
}

struct PlaceholderSettings: View {
    let title: String
    let note: String

    var body: some View {
        FeaturePlaceholderView(title: title, symbol: "gearshape", message: note)
    }
}

struct PlaceholderList: View {
    let title: String
    let rows: [String]
    var note = "These options arrive in a later phase."

    var body: some View {
        List {
            Section { ForEach(rows, id: \.self) { Text($0).foregroundStyle(.secondary) } } footer: { Text(note) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
