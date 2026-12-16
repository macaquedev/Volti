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
    var keyboard: UIKeyboardType = .default
    var allowedCharacters: CharacterSet?
    var configureField: ((UITextField) -> Void)?
    var enabled = true
    var alternative: Alternative?
    var allowsCancel = true
    let submit: (String) -> Void

    func makeUIViewController(context: Context) -> Presenter { Presenter() }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard isPresented, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: style)
        if let popover = alert.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = presenter.view.bounds
            popover.permittedArrowDirections = []
        }
        alert.overrideUserInterfaceStyle = Theme.panelScheme == .dark ? .dark : .light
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
        func add(_ title: String, destructive: Bool, enabled: Bool = true, perform: @escaping (String) -> Void) {
            let button = UIAlertAction(title: title, style: destructive ? .destructive : .default) { [weak alert] _ in
                isPresented = false
                perform(alert?.textFields?.first?.text ?? "")
            }
            button.isEnabled = enabled
            alert.addAction(button)
        }
        if allowsCancel {
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in isPresented = false })
        }
        add(action, destructive: destructive, enabled: enabled, perform: submit)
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
