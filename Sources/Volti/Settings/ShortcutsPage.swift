import SwiftUI
import UIKit

/// Page Turners & Shortcuts: tap an action, press a key or pedal, and it is assigned (shown blue).
struct ShortcutsPage: View {
    @State private var store = ShortcutStore.shared
    @State private var listening: ShortcutAction?
    @State private var conflict: (binding: KeyBinding, owner: ShortcutAction)?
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
                ForEach(ShortcutSection.allCases, id: \.self) { section in
                    SettingsGroup(header: section.rawValue, tint: Theme.settingsTint.navigation) {
                        ForEach(ShortcutAction.allCases.filter { $0.section == section }) { action in row(action) }
                    }
                }
            }
        }
        .preference(key: SettingsTitleKey.self, value: listening != nil ? "Listening\u{2026}" : nil)
        .confirmationDialog("Restore the default shortcuts?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Configuration", role: .destructive) { store.reset(); listening = nil }
        }
        .alert(
            "Already assigned", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            if let conflict {
                Text("\(conflict.binding.display) is used by \(conflict.owner.title). Remove it there before assigning it here.")
            }
        }
    }

    private func row(_ action: ShortcutAction) -> some View {
        let bindings = store.bindings(for: action)
        let selected = listening == action
        let tint = store.isCustomised(action) || selected ? Theme.panel.accent : Theme.panel.secondaryText
        return HStack(spacing: 8) {
            SettingsLabel(title: action.title, symbol: action.symbol)
            Spacer()
            if selected, !bindings.isEmpty {
                Button { store.removeAll(from: action) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.panel.mutedIcon)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shortcut.remove.\(action.rawValue)")
            }
            Text(bindings.map(\.display).joined(separator: "/"))
                .font(.system(size: 17))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 52)
        .background(selected ? Theme.panel.accent.opacity(0.18) : .clear)
        .contentShape(Rectangle())
        .opacity(action.isAvailable ? 1 : 0.35)
        ._trait(SeparatorInsetKey.self, 63)
        .onTapGesture {
            guard action.isAvailable else { return }
            listening = selected ? nil : action
        }
        .accessibilityIdentifier("shortcut.\(action.rawValue)")
    }

    private func capture(_ binding: KeyBinding) {
        guard let action = listening else { return }
        if let owner = store.add(binding, to: action) {
            if owner != action { conflict = (binding, owner) }
        }
        listening = nil
    }
}

struct SettingsTitleKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = nextValue() ?? value }
}

/// Invisible first responder that reports the next hardware key press.
private struct KeyCaptureView: UIViewControllerRepresentable {
    let isActive: Bool
    let onKey: (KeyBinding) -> Void

    func makeUIViewController(context: Context) -> CaptureController { CaptureController() }

    func updateUIViewController(_ controller: CaptureController, context: Context) {
        controller.onKey = onKey
        controller.isCapturing = isActive
    }

    final class CaptureController: UIViewController {
        var onKey: (KeyBinding) -> Void = { _ in }
        var isCapturing = false {
            didSet {
                guard isCapturing != oldValue else { return }
                if isCapturing { becomeFirstResponder() } else { resignFirstResponder() }
            }
        }

        override var canBecomeFirstResponder: Bool { isCapturing }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard isCapturing, let key = presses.compactMap(\.key).first(where: { !$0.charactersIgnoringModifiers.isEmpty }) else {
                super.pressesBegan(presses, with: event)
                return
            }
            let flags = key.modifierFlags.intersection([.command, .alternate, .control, .shift])
            onKey(KeyBinding(key.charactersIgnoringModifiers, flags: flags))
        }
    }
}
