import SwiftUI

/// UIKit lets the panel use its own appearance and reject invalid keystrokes before they appear.
struct PanelPrompt: UIViewControllerRepresentable {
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
    var centerInWindow = false
    var keyboard: UIKeyboardType = .default
    var allowedCharacters: CharacterSet?
    var configureField: ((UITextField) -> Void)?
    var isValid: ((String) -> Bool)?
    var enabled = true
    var alternative: Alternative?
    var allowsCancel = true
    let submit: (String) -> Void

    func makeUIViewController(context: Context) -> Presenter { Presenter() }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard isPresented, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: style)
        if let popover = alert.popoverPresentationController {
            let anchor: UIView = centerInWindow ? (presenter.view.window ?? presenter.view) : presenter.view
            popover.sourceView = anchor
            popover.sourceRect = anchor.bounds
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
