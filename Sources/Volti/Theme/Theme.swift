import SwiftUI

// Every theme colour lives here; values are in Palettes.swift. One-line switches:
//   Panels, menus, sidebars, utility panel: Interface style in Settings
//   Reader chrome (title bar, tabs, seek bar): fixed scheme → `chromeScheme` (light, as in forScore)
//   Display Options overlay: light or dark                 → `overlayScheme`
//   Annotation bar: light or dark                          → `annotationBarScheme`
//   Alert text fields: fixed scheme                        → `alertScheme` (nil follows the Interface setting)
//   Accent colour everywhere                               → `accent` (e.g. `.uniform(.orange)`)
// Panel colours adapt to the interface. The reader and drawing surfaces have their own schemes.
// Content colours (PDF paper, annotation inks, piano keys) stay fixed and live with their content.
enum Theme {
    static let chromeScheme: ColorScheme? = .light
    static let overlayScheme: ColorScheme = .light
    static let annotationBarScheme: ColorScheme = .light
    static let alertScheme: ColorScheme? = nil
    static var accent: AccentPalette { AccentSelection.shared.palette }

    static let panel = PanelColours()
    static let utility = UtilityColours()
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

private struct PanelSchemeKey: EnvironmentKey {
    static let defaultValue = ColorScheme.dark
}

extension EnvironmentValues {
    var panelScheme: ColorScheme {
        get { self[PanelSchemeKey.self] }
        set { self[PanelSchemeKey.self] = newValue }
    }

    var panelStyle: UIUserInterfaceStyle { panelScheme == .dark ? .dark : .light }
}

private struct WindowColorSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

extension EnvironmentValues {
    /// The appearance behind the status bar, independent of local surface overrides.
    var windowColorScheme: ColorScheme? {
        get { self[WindowColorSchemeKey.self] }
        set { self[WindowColorSchemeKey.self] = newValue }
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

extension Theme {
    /// iPadOS draws the entire status bar in one foreground colour. With a
    /// dark sidebar pinned, give the white indicators over bare paper a backdrop.
    static func needsStatusBackdrop(scheme: ColorScheme, menu: ToolbarMenu?, docked: Bool,
                                    dimmed: Bool, panel: ShellPanel?, sharing: Bool, displayOptions: Bool) -> Bool {
        if case .services? = panel { return false }
        guard scheme == .dark, !sharing, !displayOptions, panel?.dimsBackdrop != true else { return false }
        // Search changes the clock before the rising sheet reaches the status bar.
        return menu == .search || (docked && menu?.isSidebar == true && !dimmed)
    }

    /// UIKit derives the status glyphs from the presentation scheme. Follow the
    /// surface at the top edge, independently of the reader's Interface setting.
    /// Sidebars can inherit System. Panels need an explicit style when replacing
    /// a sidebar or UIKit can reuse the reader's black clock over a dark scrim.
    @MainActor static func statusBarScheme(
        panelScheme: ColorScheme?, menu: ToolbarMenu?, panel: ShellPanel?, sharing: Bool,
        displayOptions: Bool, annotations: AnnotationModel?, systemScheme: ColorScheme? = nil
    ) -> ColorScheme? {
        if displayOptions { return overlayScheme }
        if let editorScheme = panel?.editorScheme { return editorScheme }
        if case .services? = panel { return panelScheme ?? systemScheme }
        if sharing || panel?.dimsBackdrop == true { return panelScheme ?? systemScheme }
        if menu == .search { return panelScheme ?? systemScheme }
        if menu != nil && menu != .audio { return panelScheme }
        if let annotations, annotations.isEditing {
            if annotations.showsLayers { return panelScheme ?? systemScheme }
            if !annotations.barAtBottom { return annotationBarScheme }
        }
        // Audio, piano, recording and the bottom annotation bar leave the reader exposed.
        return .light
    }
}

private struct PanelAppearance: ViewModifier {
    @Environment(\.panelScheme) private var scheme
    @Environment(\.windowColorScheme) private var window
    enum Kind { case surface, presentation, overlay }
    let kind: Kind

    @ViewBuilder func body(content: Content) -> some View {
        switch kind {
        case .surface:
            content.environment(\.colorScheme, scheme)
        case .presentation:
            content
                .environment(\.windowColorScheme, scheme)
                .modifier(PresentationAppearance(scheme: scheme))
        case .overlay:
            // An insert card can be white over a dark page editor. UIKit
            // needs the exposed editor's appearance for every stacked cover.
            content
                .environment(\.colorScheme, scheme)
                .presentationBackground(.clear)
                .modifier(PresentationAppearance(scheme: window ?? scheme))
        }
    }
}

private struct PresentationAppearance: ViewModifier {
    @Environment(ViewingSettings.self) private var settings
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(scheme)
            .statusBarHidden(!settings.showStatusBar)
    }
}

private struct AccentUpdates: ViewModifier {
    @AppStorage(ThemeTints.lightKey) private var light = ThemeTints.defaultLight
    @AppStorage(ThemeTints.darkKey) private var dark = ThemeTints.defaultDark

    func body(content: Content) -> some View {
        content.onChange(of: [light, dark], initial: true) { AccentSelection.shared.reload() }
    }
}

extension View {
    func themedRoot(_ scheme: ColorScheme, statusBarScheme: ColorScheme?) -> some View {
        environment(\.panelScheme, scheme)
            .environment(\.colorScheme, scheme)
            .environment(\.windowColorScheme, statusBarScheme ?? scheme)
            .tint(Theme.chrome.accent)
            .modifier(AccentUpdates())
            .modifier(PresentationAppearance(scheme: statusBarScheme))
    }

    /// Full-screen covers own their own UIKit presentation, unlike in-window panels.
    func panelPresentation() -> some View {
        modifier(PanelAppearance(kind: .presentation))
    }

    func panelOverlay() -> some View { modifier(PanelAppearance(kind: .overlay)) }
    func panelSurface() -> some View { modifier(PanelAppearance(kind: .surface)) }
    func chromeSurface() -> some View { modifier(OptionalColorScheme(scheme: Theme.chromeScheme)) }
    func overlaySurface() -> some View { environment(\.colorScheme, Theme.overlayScheme) }
    func annotationBarSurface() -> some View { environment(\.colorScheme, Theme.annotationBarScheme) }

    /// Keeps an alert's text field legible when the alert is raised from a panel whose scheme differs from the window's.
    func alertTextField() -> some View { modifier(AlertTextFieldScheme()) }
}
