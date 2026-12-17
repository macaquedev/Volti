import SwiftUI

struct ArchiveShareOptions: View {
    let title: String
    let kind: ShareFormat.ArchiveKind
    let action: String
    @Binding var defaults: ArchivePreferences
    let submit: (ArchivePreferences) -> Void

    @State private var prefs: ArchivePreferences
    @State private var setDefault = false

    init(title: String, kind: ShareFormat.ArchiveKind, action: String, defaults: Binding<ArchivePreferences>,
         submit: @escaping (ArchivePreferences) -> Void) {
        self.title = title
        self.kind = kind
        self.action = action
        self._defaults = defaults
        self.submit = submit
        self._prefs = State(initialValue: defaults.wrappedValue.unrestricted)
    }

    var body: some View {
        ShareOptionsPage(title: title, action: action, submit: {
            if setDefault { defaults = prefs.unrestricted }
            submit(prefs.limitSharing ? prefs : prefs.unrestricted)
        }) {
            switch kind {
            case .score:
                scoreOptions
            case .setlist:
                SettingsGroup(footer: prefs.editable ? "Compatible with forScore 12.0 or later" : nil,
                              tint: Theme.panel.accent) {
                    SettingsPickerRow(title: "Format", options: [(false, "Most compatible"), (true, "Editable")],
                                      selection: $prefs.editable)
                    defaultToggle
                }
                .padding(.top, 7)
            case .text:
                SettingsGroup(header: "Options", tint: Theme.panel.accent) {
                    SettingsToggleRow(title: "Numbers", isOn: $prefs.numbers, identifier: "share.numbers")
                    SettingsToggleRow(title: "Composers", isOn: $prefs.composers, identifier: "share.composers")
                    SettingsToggleRow(title: "Sort alphabetically", isOn: $prefs.alphabetical, identifier: "share.alphabetical")
                    defaultToggle
                }
            }
        }
    }

    private var defaultToggle: some View {
        SettingsToggleRow(title: kind == .text ? "Default to these settings" : "Set as default",
                          isOn: $setDefault, identifier: "share.default")
    }

    @ViewBuilder
    private var scoreOptions: some View {
        SettingsGroup(tint: Theme.panel.accent) {
            SettingsToggleRow(title: "Include extras", isOn: $prefs.extras, identifier: "share.extras")
        }
        .padding(.top, 7)
        SettingsGroup(header: "Restrictions",
                      footer: "Volti cannot protect shared files or enforce an expiration date.",
                      tint: Theme.panel.accent) {
            SettingsToggleRow(title: "Limit sharing", isOn: $prefs.limitSharing, identifier: "share.limitSharing")
                .disabled(true)
            SettingsButtonRow(title: "Self-destruct", value: "Never", showsChevron: true) {}
                .disabled(true)
                .opacity(0.3)
        }
        SettingsGroup(tint: Theme.panel.accent) { defaultToggle }
            .padding(.top, 9)
    }
}
