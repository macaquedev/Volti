import SwiftUI

/// UIKit lets the panel use its own appearance and reject invalid keystrokes before they appear.
struct PanelTextPrompt: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let title: String
    let initialValue: String
    let action: String
    var keyboard: UIKeyboardType = .default
    var allowedCharacters: CharacterSet?
    let submit: (String) -> Void

    func makeUIViewController(context: Context) -> Presenter { Presenter() }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        guard isPresented, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.overrideUserInterfaceStyle = Theme.panelScheme == .dark ? .dark : .light
        alert.view.tintColor = .label
        presenter.allowedCharacters = allowedCharacters
        alert.addTextField { field in
            field.text = initialValue
            field.keyboardType = keyboard
            field.autocorrectionType = .no
            field.smartDashesType = .no
            field.delegate = presenter
            field.tintColor = .systemBlue
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in isPresented = false })
        alert.addAction(UIAlertAction(title: action, style: .default) { [weak alert] _ in
            isPresented = false
            submit(alert?.textFields?.first?.text ?? "")
        })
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
