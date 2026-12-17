import SwiftUI

/// UIKit lets the panel use its own appearance and reject invalid keystrokes before they appear.
struct PanelPrompt: UIViewControllerRepresentable {
    enum Anchor {
        case control, window, controlColumn
    }

    struct Alternative {
        let title: String
        var destructive = false
        let perform: (String) -> Void
    }

    @Binding var isPresented: Bool
    let title: String
    var message: String?
    var initialValue: String?
    let action: String
    var destructive = false
    var style: UIAlertController.Style = .alert
    var anchor: Anchor = .control
    var keyboard: UIKeyboardType = .default
    var allowedCharacters: CharacterSet?
    var configureField: ((UITextField) -> Void)?
    var isValid: ((String) -> Bool)?
    var enabled = true
    var alternative: Alternative?
    var allowsCancel = true
    let submit: (String) -> Void

    func makeUIViewController(context: Context) -> Presenter {
        let presenter = Presenter()
        // Only the presented alert handles input. A transparent anchor can
        // otherwise consume taps anywhere in the underlying menu.
        presenter.view.isUserInteractionEnabled = false
        return presenter
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard isPresented, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: style)
        if let popover = alert.popoverPresentationController {
            let control: UIView = presenter.view
            let view: UIView = anchor == .control ? control : (control.window ?? control)
            var rect = view.bounds
            if anchor == .controlColumn {
                let column = control.convert(control.bounds, to: view)
                rect.origin.x = column.minX
                rect.size.width = column.width
            }
            popover.sourceView = view
            popover.sourceRect = rect
            popover.permittedArrowDirections = []
        }
        alert.overrideUserInterfaceStyle = context.environment.panelStyle
        alert.view.tintColor = .label
        if let initialValue, style == .alert {
            presenter.allowedCharacters = allowedCharacters
            alert.addTextField { field in
                field.text = initialValue
                field.keyboardType = keyboard
                field.autocorrectionType = .no
                field.smartDashesType = .no
                field.delegate = presenter
                field.tintColor = .systemBlue
                configureField?(field)
            }
        }
        @discardableResult
        func add(_ title: String, destructive: Bool, enabled: Bool = true, perform: @escaping (String) -> Void) -> UIAlertAction {
            let button = UIAlertAction(title: title, style: destructive ? .destructive : .default) { [weak alert] _ in
                isPresented = false
                perform(alert?.textFields?.first?.text ?? "")
            }
            button.isEnabled = enabled
            alert.addAction(button)
            return button
        }
        if allowsCancel {
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in isPresented = false })
        }
        let primary = add(action, destructive: destructive, enabled: enabled, perform: submit)
        if let field = alert.textFields?.first, let isValid {
            primary.isEnabled = enabled && isValid(field.text ?? "")
            field.addAction(UIAction { [weak field, weak primary] _ in
                primary?.isEnabled = enabled && isValid(field?.text ?? "")
            }, for: .editingChanged)
        }
        if let alternative {
            add(alternative.title, destructive: alternative.destructive, perform: alternative.perform)
        }
        presenter.present(alert, animated: true)
    }

    final class Presenter: UIViewController, UITextFieldDelegate {
        var allowedCharacters: CharacterSet?

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            guard let allowedCharacters else { return true }
            return string.unicodeScalars.allSatisfy(allowedCharacters.contains)
        }
    }
}
