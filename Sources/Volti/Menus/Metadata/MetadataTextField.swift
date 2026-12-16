import SwiftUI
import UIKit

/// Move focus in the same keyboard event, without two independently updating
/// SwiftUI rows trying to resign and acquire first responder at once.
@MainActor
final class MetadataInputGroup {
    private let fields = NSMapTable<NSString, UITextField>.strongToWeakObjects()

    func register(_ input: UITextField, for field: MetadataField) {
        fields.setObject(input, forKey: field.rawValue as NSString)
    }

    func advance(from field: MetadataField, backwards: Bool) {
        guard let next = field.adjacent(backwards: backwards) else { return }
        fields.object(forKey: next.rawValue as NSString)?.becomeFirstResponder()
    }
}

/// Keep UIKit's active editing buffer in sync when a keystroke changes
/// formatting or turns on Apply. Ordinary text and marked input stay native.
struct MetadataTextField: UIViewRepresentable {
    let editor: MetadataEditor
    let field: MetadataField
    let prompt: String
    let applied: Bool
    let inputs: MetadataInputGroup
    let text: String

    func makeUIView(context: Context) -> Input {
        let input = Input()
        inputs.register(input, for: field)
        input.delegate = input
        input.addTarget(input, action: #selector(Input.changed), for: .editingChanged)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        input.autocorrectionType = .no
        input.keyboardType = field == .duration || field == .tempo ? .numberPad : .default
        input.tintColor = UIColor(Theme.panel.accent)
        return input
    }

    func updateUIView(_ input: Input, context: Context) {
        input.owner = self
        input.overrideUserInterfaceStyle = context.environment.panelStyle
        if input.placeholder != prompt {
            input.attributedPlaceholder = NSAttributedString(
                string: prompt, attributes: [.foregroundColor: UIColor(Theme.panel.placeholderText)])
        }
        if input.markedTextRange == nil {
            input.show(text, applied: applied)
        }
    }

    final class Input: UITextField, UITextFieldDelegate {
        fileprivate var owner: MetadataTextField!

        func textFieldDidBeginEditing(_ textField: UITextField) {
            owner.editor.focus(owner.field)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if owner.editor.focusedField == owner.field { owner.editor.focus(nil) }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            resignFirstResponder()
            return false
        }

        override var keyCommands: [UIKeyCommand]? {
            var commands = super.keyCommands ?? []
            for modifiers: UIKeyModifierFlags in [[], .shift] {
                let command = UIKeyCommand(input: "\t", modifierFlags: modifiers, action: #selector(tab(_:)))
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
            return commands
        }

        @objc private func tab(_ command: UIKeyCommand) {
            owner.inputs.advance(from: owner.field, backwards: command.modifierFlags.contains(.shift))
        }

        @objc fileprivate func changed() {
            guard markedTextRange == nil else { return }
            let formatted = owner.editor.edit(text ?? "", in: owner.field)
            show(formatted, applied: owner.editor.applied.contains(owner.field))
        }

        fileprivate func show(_ value: String, applied: Bool) {
            let weight: UIFont.Weight = applied ? .medium : .regular
            let style = UIFont.systemFont(ofSize: 15, weight: weight)
            let colour: UIColor = applied ? .label : .secondaryLabel
            let raw = text ?? ""
            guard raw != value || font != style || textColor != colour else { return }
            let selection = isFirstResponder ? selectedTextRange.map { range in
                let start = offset(from: beginningOfDocument, to: range.start)
                let end = offset(from: beginningOfDocument, to: range.end)
                if raw == value { return start..<end }
                return owner.field.selection(start..<end, from: raw, to: value)
            } : nil
            if font != style { font = style }
            if textColor != colour { textColor = colour }
            if raw != value { text = value }
            if let selection, let start = position(from: beginningOfDocument, offset: selection.lowerBound),
               let end = position(from: beginningOfDocument, offset: selection.upperBound) {
                selectedTextRange = textRange(from: start, to: end)
            }
        }
    }
}
