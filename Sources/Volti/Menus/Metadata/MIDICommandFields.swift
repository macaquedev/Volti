import SwiftUI
import UIKit

@MainActor
struct MIDICommandFields: View {
    @Binding var command: MIDICommand
    let isButton: Bool
    var takeFocus: ((MIDIButtonFocus.Field) -> Bool)?

    var body: some View {
        VStack(spacing: 5) {
            Text(command.kind.fieldTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(height: 16)
            HStack(spacing: 8) {
                switch command.kind {
                case .program:
                    channel
                    number($command.msb, "MSB", "Bank MSB")
                    number($command.lsb, "LSB", "Bank LSB")
                    number($command.program, "0–127", "Program")
                case .control:
                    channel
                    controlMenu
                    number($command.value, "0–127", "Control value")
                case .hex:
                    Group {
                        if isButton {
                            MIDIButtonHexField(text: $command.hex, takeFocus: takeFocus)
                        } else {
                            TextEditor(text: $command.hex)
                                .font(.system(size: 12, design: .monospaced))
                                .textInputAutocapitalization(.characters)
                                .keyboardType(.asciiCapable)
                                .autocorrectionDisabled()
                                .scrollContentBackground(.hidden)
                        }
                    }
                    .frame(width: 210, height: 60)
                    .background(Theme.panel.selectedRow, in: RoundedRectangle(cornerRadius: 5))
                    .accessibilityLabel("Hex codes")
                case .song:
                    number($command.song, "0", "Song", first: .song)
                case .delay:
                    number($command.milliseconds, "0", "Delay in milliseconds", MIDICommand.delayRange, first: .delay)
                }
            }
        }
        .tint(Theme.panel.accent)
        .frame(height: command.kind.rowHeight)
    }

    private var channel: some View { number($command.channel, "Ch.", "Channel", 1...16, first: .channel) }

    private func number(_ value: Binding<Int?>, _ prompt: String, _ label: String,
                        _ range: ClosedRange<Int> = 0...127, first: MIDIButtonFocus.Field? = nil) -> some View {
        MIDINumberField(value: value, prompt: prompt, label: label, range: range, first: first, takeFocus: takeFocus)
            .frame(width: 48, height: 30)
            .background(Theme.panel.selectedRow, in: RoundedRectangle(cornerRadius: 5))
    }

    private var controlMenu: some View {
        Menu {
            ForEach(0...127, id: \.self) { number in
                Button(MIDIFieldText.controlTitle(number)) { command.control = number }
            }
        } label: {
            HStack(spacing: 0) {
                Text(command.control.map(String.init) ?? "CC")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(command.control == nil ? Theme.panel.tertiaryText : Theme.panel.primaryText)
                    .frame(width: 42)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 34)
            }
            .frame(height: 30)
            .background(Theme.panel.selectedRow, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Controller")
        .accessibilityValue(command.control.map(MIDIFieldText.controlTitle) ?? "CC")
    }
}

private enum MIDIFieldText {
    static func number(_ text: String, previous: Int?, in range: ClosedRange<Int>) -> Int? {
        if text.isEmpty { return nil }
        guard text.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(text), range.contains(number) else { return previous }
        return number
    }

    private static let names = [
        0: "Bank Select", 1: "Modulation Wheel", 2: "Breath Controller", 4: "Foot Pedal",
        5: "Portamento Time", 6: "Data Entry", 7: "Volume", 8: "Balance", 10: "Pan Position",
        11: "Expression", 12: "Effect Control 1", 13: "Effect Control 2",
    ]

    static func controlTitle(_ number: Int) -> String {
        guard let name = names[number] else { return String(number) }
        return "\(number) (\(name) MSB)"
    }
}

// Recheck the mounted input's current binding after SwiftUI updates or reuses the row.
@MainActor
private func requestMIDIFocus<Input: UIView>(_ input: Input, requested: @escaping @MainActor (Input) -> Bool) {
    guard input.window != nil else { return }
    DispatchQueue.main.async { [weak input] in
        guard let input, input.window != nil, requested(input) else { return }
        input.becomeFirstResponder()
    }
}

private struct MIDIButtonHexField: UIViewRepresentable {
    @Binding var text: String
    let takeFocus: ((MIDIButtonFocus.Field) -> Bool)?

    func makeUIView(context: Context) -> Input {
        let field = Input()
        field.delegate = field
        field.backgroundColor = .clear
        field.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.textColor = UIColor(Theme.panel.primaryText)
        field.tintColor = UIColor(Theme.panel.accent)
        field.autocapitalizationType = .allCharacters
        field.autocorrectionType = .no
        field.keyboardType = .asciiCapable
        return field
    }

    func updateUIView(_ field: Input, context: Context) {
        field.owner = self
        field.overrideUserInterfaceStyle = context.environment.panelStyle
        field.isEditable = context.environment.isEnabled
        if field.text != text, field.markedTextRange == nil { field.text = text }
        field.requestInitialFocus()
    }

    final class Input: UITextView, UITextViewDelegate {
        fileprivate var owner: MIDIButtonHexField!

        override func didMoveToWindow() {
            super.didMoveToWindow()
            requestInitialFocus()
        }

        func requestInitialFocus() {
            guard owner?.takeFocus != nil else { return }
            requestMIDIFocus(self) { $0.isEditable && $0.owner.takeFocus?(.hex) == true }
        }

        func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
            if traitCollection.userInterfaceIdiom == .pad, inputView == nil {
                inputView = MIDIInputPad(field: self, layout: .hexadecimal)
            }
            return true
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            (inputView as? MIDIInputPad)?.stopDeleting()
        }

        func textViewDidChange(_ textView: UITextView) {
            if markedTextRange == nil, text != owner.text { owner.text = text }
        }
    }
}

private struct MIDINumberField: UIViewRepresentable {
    @Binding var value: Int?
    let prompt: String
    let label: String
    let range: ClosedRange<Int>
    let first: MIDIButtonFocus.Field?
    let takeFocus: ((MIDIButtonFocus.Field) -> Bool)?

    func makeUIView(context: Context) -> Input {
        let field = Input()
        field.delegate = field
        field.keyboardType = .numberPad
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.textAlignment = .center
        field.tintColor = UIColor(Theme.panel.accent)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(field, action: #selector(Input.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Input, context: Context) {
        field.owner = self
        field.overrideUserInterfaceStyle = context.environment.panelStyle
        field.isEnabled = context.environment.isEnabled
        field.accessibilityLabel = label
        field.attributedPlaceholder = NSAttributedString(
            string: prompt, attributes: [.foregroundColor: UIColor(Theme.panel.tertiaryText)])
        let formatted = value.map(String.init) ?? ""
        if field.text != formatted { field.text = formatted }
        field.requestInitialFocus()
    }

    final class Input: UITextField, UITextFieldDelegate {
        fileprivate var owner: MIDINumberField!

        override func didMoveToWindow() {
            super.didMoveToWindow()
            requestInitialFocus()
        }

        func requestInitialFocus() {
            guard owner?.first != nil, owner?.takeFocus != nil else { return }
            requestMIDIFocus(self) { input in
                guard input.isEnabled, let first = input.owner.first else { return false }
                return input.owner.takeFocus?(first) == true
            }
        }

        func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
            if traitCollection.userInterfaceIdiom == .pad, inputView == nil {
                inputView = MIDIInputPad(field: self, layout: .decimal)
            }
            return true
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            resignFirstResponder()
            return false
        }

        @objc fileprivate func changed() {
            let raw = text ?? ""
            let number = MIDIFieldText.number(raw, previous: owner.value, in: owner.range)
            if number != owner.value { owner.value = number }
            let formatted = number.map(String.init) ?? ""
            if raw != formatted { text = formatted }
        }
    }
}

/// Use the current field's native editing operations for selection, replacement
/// and deletion. Hardware typing and paste follow the same validation path.
private final class MIDIInputPad: UIInputView {
    private let grid = UIStackView()
    private let layout: MIDIInputLayout
    private var deletion: Task<Void, Never>?

    init(field: UIView & UIKeyInput, layout: MIDIInputLayout) {
        self.layout = layout
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 216), inputViewStyle: .keyboard)
        overrideUserInterfaceStyle = field.overrideUserInterfaceStyle
        grid.axis = .vertical
        grid.spacing = layout.spacing
        grid.distribution = .fillEqually
        addSubview(grid)
        for row in layout.rows {
            let stack = UIStackView()
            stack.spacing = layout.spacing
            stack.distribution = .fillEqually
            for key in row {
                let button = UIButton(type: .system)
                button.tintColor = .label
                if key == "\n" || key == " " {
                    let newline = key == "\n"
                    button.setTitle(newline ? "↵" : "␣", for: .normal)
                    button.titleLabel?.font = .monospacedSystemFont(ofSize: 22, weight: .semibold)
                    button.accessibilityLabel = newline ? "Return" : "Space"
                    if newline {
                        button.backgroundColor = UIColor(Theme.panel.accent)
                        button.tintColor = .black
                    }
                } else if key.count == 1 {
                    button.setTitle(key, for: .normal)
                    button.titleLabel?.font = .monospacedSystemFont(ofSize: 30, weight: .regular)
                    button.backgroundColor = UIColor(Theme.panel.selectedRow)
                } else {
                    button.setImage(UIImage(systemName: key, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19)), for: .normal)
                    button.accessibilityLabel = key == "delete.left" ? "Delete" : "Dismiss keyboard"
                }
                let action = MIDIInputLayout.Action(key)
                if layout == .hexadecimal, action == .delete {
                    button.addAction(UIAction { [weak self, weak field] _ in
                        guard let field, field.isFirstResponder else { return }
                        self?.startDeleting(in: field)
                    }, for: .touchDown)
                    button.addAction(UIAction { [weak self] _ in
                        self?.stopDeleting()
                    }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
                } else {
                    button.addAction(UIAction { [weak self, weak field] _ in
                        guard let field, field.isFirstResponder else { return }
                        switch action {
                        case .delete: field.deleteBackward()
                        case .dismiss:
                            self?.stopDeleting()
                            field.resignFirstResponder()
                        case .insert(let text): field.insertText(text)
                        }
                    }, for: .touchUpInside)
                }
                stack.addArrangedSubview(button)
            }
            grid.addArrangedSubview(stack)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func startDeleting(in field: UIView & UIKeyInput) {
        stopDeleting()
        field.deleteBackward()
        deletion = Task { [weak self, weak field] in
            var delay = MIDIInputLayout.deleteDelay
            while !Task.isCancelled {
                do { try await Task.sleep(for: delay) } catch { return }
                guard !Task.isCancelled, self?.window != nil,
                      let field, field.isFirstResponder, field.hasText else { return }
                field.deleteBackward()
                delay = MIDIInputLayout.deleteInterval
            }
        }
    }

    func stopDeleting() {
        deletion?.cancel()
        deletion = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopDeleting() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = layout.size
        let width = min(bounds.width, size.width)
        grid.frame = CGRect(x: (bounds.width - width) / 2, y: layout == .hexadecimal ? 1 : 0,
                            width: width, height: min(bounds.height, size.height))
    }
}
