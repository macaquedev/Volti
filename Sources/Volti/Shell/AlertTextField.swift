import SwiftUI

private struct WindowColorSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

extension EnvironmentValues {
    /// The scheme UIKit alerts are drawn in, unaffected by the dark-panel override menus apply.
    var windowColorScheme: ColorScheme? {
        get { self[WindowColorSchemeKey.self] }
        set { self[WindowColorSchemeKey.self] = newValue }
    }
}

private struct WindowColorSchemeRecorder: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.environment(\.windowColorScheme, scheme)
    }
}

private struct AlertTextFieldScheme: ViewModifier {
    @Environment(\.windowColorScheme) private var windowScheme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, windowScheme ?? scheme)
    }
}

extension View {
    func recordsWindowColorScheme() -> some View { modifier(WindowColorSchemeRecorder()) }

    /// Keeps an alert's text field legible when the alert is raised from a dark panel.
    func alertTextField() -> some View { modifier(AlertTextFieldScheme()) }
}
