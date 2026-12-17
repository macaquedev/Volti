import SwiftUI
import UIKit

struct ShortcutsPage: View {
    @State private var store = ShortcutStore.shared
    @State private var listening: ShortcutAction?
    @State private var confirmingReset = false

    var body: some View {
        ZStack {
            KeyCaptureView(isActive: listening != nil) { binding in capture(binding) }
                .frame(width: 0, height: 0)
            SettingsScroll {
                SettingsGroup {
                    SettingsToggleRow(title: "Allow turns in annotation/crop mode", isOn: $store.allowsTurnsWhileEditing)
                    SettingsButtonRow(title: "Reset Configuration\u{2026}") { confirmingReset = true }
                }
                .padding(.top, 8)
                ForEach(ShortcutSection.allCases, id: \.self) { section in
                    let actions = ShortcutAction.allCases.filter { $0.section == section }
                    SettingsGroup(header: section.rawValue, tint: Theme.settingsTint.navigation) {
                        ForEach(actions) { action in
                            row(action, first: actions.first == action, last: actions.last == action)
                        }
                    }
                }
            }
        }
        .preference(key: SettingsTitleKey.self, value: listening != nil ? "Listening\u{2026}" : nil)
        .confirmationDialog("Restore the default shortcuts?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Configuration", role: .destructive) { store.reset(); listening = nil }
        }
    }

    private func row(_ action: ShortcutAction, first: Bool, last: Bool) -> some View {
        let keys = store.bindings(for: action)
        let selected = listening == action
        let single = !selected && keys.custom.count == 1
        return HStack(spacing: 0) {
            Button {
                listening = selected ? nil : action
            } label: {
                HStack(spacing: 8) {
                    SettingsActionIcon(action: .shortcut(action))
                        .padding(.trailing, 7)
                    SettingsLabel(title: action.title)
                    Spacer(minLength: 0)
                    if selected {
                        Text("…").foregroundStyle(Theme.settingsTint.navigation)
                    } else if keys.custom.isEmpty {
                        Text(defaultLabel(keys.defaults, for: action)).foregroundStyle(Theme.panel.secondaryText)
                    } else if single {
                        Text(keys.custom[0].display).foregroundStyle(Theme.settingsTint.navigation)
                    }
                }
                .font(.system(size: 17))
                .padding(.leading, 20)
                .padding(.trailing, selected || keys.custom.isEmpty ? 20 : 10)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!action.isAvailable)
            .accessibilityIdentifier("shortcut.\(action.rawValue)")

            if single {
                Button { store.remove(keys.custom[0], from: action, expected: keys.custom) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.panel.primaryText.opacity(0.16))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 13)
                .accessibilityLabel("Remove \(keys.custom[0].display)")
                .accessibilityIdentifier("shortcut.remove.\(action.rawValue)")
            } else if !selected && keys.custom.count > 1 {
                keyMenu(keys.custom, for: action)
            }
        }
        .background {
            if selected {
                UnevenRoundedRectangle(
                    topLeadingRadius: first ? 26 : 0, bottomLeadingRadius: last ? 26 : 0,
                    bottomTrailingRadius: last ? 26 : 0, topTrailingRadius: first ? 26 : 0
                ).fill(Theme.panel.headerControl)
            }
        }
        .opacity(action.isAvailable ? 1 : 0.35)
        ._trait(SeparatorInsetKey.self, 63)
    }

    // The space and return alternatives still work in the reader.
    private func defaultLabel(_ keys: [KeyBinding], for action: ShortcutAction) -> String {
        keys.filter { key in
            if action.isPageTurn { return key.input != " " && key.input != "\r" }
            return store.action(for: key) == action
        }.map(\.display).joined(separator: "/")
    }

    private func keyMenu(_ keys: [KeyBinding], for action: ShortcutAction) -> some View {
        Menu {
            ForEach(keys, id: \.self) { key in
                Button(key.display, systemImage: "xmark.circle") {
                    store.remove(key, from: action, expected: keys)
                }
            }
            Divider()
            Button("Clear All", systemImage: "xmark.circle", role: .destructive) {
                store.remove(nil, from: action, expected: keys)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 21))
                .foregroundStyle(Theme.settingsTint.navigation)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .tint(Theme.panel.primaryText)
        .padding(.trailing, 18)
        .accessibilityLabel("Manage shortcuts for \(action.title)")
        .accessibilityIdentifier("shortcut.manage.\(action.rawValue)")
    }

    private func capture(_ binding: KeyBinding) {
        guard let action = listening, action.isAvailable, store.add(binding, to: action) == nil else { return }
        listening = nil
    }
}

struct SettingsTitleKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}
