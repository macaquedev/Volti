import SwiftUI

// Every theme colour lives here; values are in Palettes.swift. One-line switches:
//   Panels, menus, sidebars, utility panel: light or dark  → `panelScheme`
//   Reader chrome (title bar, tabs, seek bar): fixed scheme → `chromeScheme` (nil follows the Interface setting)
//   Display Options overlay: light or dark                 → `overlayScheme`
//   Annotation bar: light or dark                          → `annotationBarScheme`
//   Alert text fields: fixed scheme                        → `alertScheme` (nil follows the Interface setting)
//   Accent colour everywhere                               → `accent` (e.g. `.uniform(.orange)`)
// Palettes are authored for their default scheme and mirror their greys when the scheme is flipped.
// Content colours (PDF paper, annotation inks, piano keys) stay fixed and live with their content.
enum Theme {
    static let panelScheme: ColorScheme = .dark
    static let chromeScheme: ColorScheme? = nil
    static let overlayScheme: ColorScheme = .light
    static let annotationBarScheme: ColorScheme = .light
    static let alertScheme: ColorScheme? = nil
    static let accent: AccentPalette = .forScoreBlue

    static let panel = PanelColours(Shade(authoredFor: .dark, shownIn: panelScheme))
    static let utility = UtilityColours(Shade(authoredFor: .dark, shownIn: panelScheme))
    static let chrome = ChromeColours()
    static let reader = ReaderColours()
    static let overlay = OverlayColours(Shade(authoredFor: .light, shownIn: overlayScheme))
    static let annotationBar = AnnotationBarColours(Shade(authoredFor: .light, shownIn: annotationBarScheme))
    static let settingsTint = SettingsTints()
    static let page = PageColours()
    static let status = StatusColours()
    static let shadow = Color.black
}

/// Greys written for one scheme, mirrored when shown in the other.
struct Shade: Sendable {
    let authoredFor: ColorScheme
    let shownIn: ColorScheme

    private var mirrored: Bool { authoredFor != shownIn }

    func grey(_ white: Double) -> Color {
        Color(white: mirrored ? 1 - white : white)
    }

    func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        mirrored ? Color(red: 1 - red, green: 1 - green, blue: 1 - blue) : Color(red: red, green: green, blue: blue)
    }

    /// The authored scheme's foreground (white on dark) at an opacity.
    func ink(_ opacity: Double) -> Color {
        grey(authoredFor == .dark ? 1 : 0).opacity(opacity)
    }

    /// The authored scheme's background (black on dark) at an opacity.
    func wash(_ opacity: Double) -> Color {
        grey(authoredFor == .dark ? 0 : 1).opacity(opacity)
    }
}

extension InterfaceStyle {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

private struct WindowColorSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

extension EnvironmentValues {
    /// The scheme UIKit alerts are drawn in, unaffected by surface overrides such as `panelSurface()`.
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
        content.environment(\.colorScheme, Theme.alertScheme ?? windowScheme ?? scheme)
    }
}

private struct OptionalColorScheme: ViewModifier {
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        if let scheme {
            content.environment(\.colorScheme, scheme)
        } else {
            content
        }
    }
}

extension View {
    /// Applies the app-wide scheme, accent tint and alert bookkeeping; use once, at the root.
    func themedRoot(_ style: InterfaceStyle) -> some View {
        modifier(WindowColorSchemeRecorder())
            .tint(Theme.chrome.accent)
            .preferredColorScheme(style.colorScheme)
    }

    func panelSurface() -> some View { environment(\.colorScheme, Theme.panelScheme) }
    func chromeSurface() -> some View { modifier(OptionalColorScheme(scheme: Theme.chromeScheme)) }
    func overlaySurface() -> some View { environment(\.colorScheme, Theme.overlayScheme) }
    func annotationBarSurface() -> some View { environment(\.colorScheme, Theme.annotationBarScheme) }

    /// Keeps an alert's text field legible when the alert is raised from a panel whose scheme differs from the window's.
    func alertTextField() -> some View { modifier(AlertTextFieldScheme()) }
}
