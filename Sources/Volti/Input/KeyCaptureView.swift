import SwiftUI
import UIKit

/// Editors register specific commands. The shortcut picker listens for any
/// hardware key, including pedal keys that would normally turn a page.
struct KeyCaptureView: UIViewRepresentable {
    let isActive: Bool
    var commands: [KeyBinding] = []
    let onKey: (KeyBinding) -> Void

    func makeUIView(context: Context) -> CaptureView { CaptureView() }

    func updateUIView(_ view: CaptureView, context: Context) {
        view.onKey = onKey
        view.commands = commands
        view.active = isActive
    }

    final class CaptureView: UIView {
        var commands: [KeyBinding] = []
        var onKey: (KeyBinding) -> Void = { _ in }
        var active = false {
            didSet { if active != oldValue { refreshFocus() } }
        }

        override var canBecomeFirstResponder: Bool { active }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refreshFocus()
        }

        private func refreshFocus() {
            if active && window != nil { becomeFirstResponder() }
            else if isFirstResponder { resignFirstResponder() }
        }

        override var keyCommands: [UIKeyCommand]? {
            guard active, !commands.isEmpty else { return nil }
            return commands.map { $0.keyCommand(action: #selector(receive(_:))) }
        }

        @objc private func receive(_ command: UIKeyCommand) {
            if active, let input = command.input { onKey(KeyBinding(input, flags: command.modifierFlags)) }
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard active, commands.isEmpty,
                  let key = presses.compactMap(\.key).first(where: { !$0.charactersIgnoringModifiers.isEmpty }) else {
                super.pressesBegan(presses, with: event)
                return
            }
            let flags = key.modifierFlags.intersection([.command, .alternate, .control, .shift])
            onKey(KeyBinding(key.charactersIgnoringModifiers, flags: flags))
        }
    }
}
