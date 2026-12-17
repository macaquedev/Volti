import SwiftUI
import Observation
import os

/// SwiftUI resolves these through each view's traits, including presented windows.
/// Pair the complete colors so each appearance can have its own alpha.
private extension Color {
    static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            (traits.userInterfaceStyle == .dark ? dark : light).resolvedColor(with: traits)
        })
    }

    static func panelGrey(_ dark: CGFloat, light: CGFloat? = nil) -> Color {
        adaptive(dark: UIColor(white: dark, alpha: 1), light: UIColor(white: light ?? 1 - dark, alpha: 1))
    }
}

struct AccentPalette: Sendable {
    /// App tint, active tab, checkmarks in system menus.
    let chrome: Color
    /// Selections, buttons and icons inside panels and sidebars.
    let panel: Color
    /// Share actions sit over a white thumbnail even with a dark interface.
    let onPaper: Color
    /// Metronome, tuner and pitch pipe.
    let utility: Color
    /// Annotation bar and layers.
    let annotation: Color

    private static let lightAccent = UIColor(red: 0, green: 157.0 / 255, blue: 202.0 / 255, alpha: 1)

    static func configured(light: String, dark: String) -> AccentPalette {
        // Preserve the measured defaults, including the utility panel's lighter dark-mode blue.
        let day = light == ThemeTints.defaultLight ? lightAccent : ThemeTints.uiColor(light)
        let night = dark == ThemeTints.defaultDark ? nil : ThemeTints.uiColor(dark)
        return AccentPalette(
            chrome: Color(red: 0.12, green: 0.64, blue: 0.78),
            panel: .adaptive(dark: night ?? UIColor(red: 26.0 / 255, green: 184.0 / 255, blue: 229.0 / 255, alpha: 1),
                             light: day),
            onPaper: light == ThemeTints.defaultLight
                ? Color(red: 0, green: 120.0 / 255, blue: 165.0 / 255) : Color(uiColor: day),
            utility: .adaptive(dark: night ?? UIColor(red: 0.31, green: 0.69, blue: 0.89, alpha: 1), light: day),
            annotation: Color(red: 0, green: 157.0 / 255, blue: 202.0 / 255))
    }

    static func uniform(_ colour: Color) -> AccentPalette {
        AccentPalette(chrome: colour, panel: colour, onPaper: colour, utility: colour, annotation: colour)
    }
}

/// Static palette lookups are also used by nonisolated text formatting helpers.
/// Only publish when the persisted pair changes, without rebuilding the reader or its drafts.
final class AccentSelection: Observable, Sendable {
    static let shared = AccentSelection()
    private let observation = ObservationRegistrar()
    private let value = OSAllocatedUnfairLock(initialState: AccentPalette.configured(
        light: ThemeTints.light, dark: ThemeTints.dark))

    var palette: AccentPalette {
        observation.access(self, keyPath: \.palette)
        return value.withLock { $0 }
    }

    @MainActor func reload() {
        let updated = AccentPalette.configured(light: ThemeTints.light, dark: ThemeTints.dark)
        observation.withMutation(of: self, keyPath: \.palette) {
            value.withLock { $0 = updated }
        }
    }
}

/// Sidebars, menus, cards, sheets and the layers panel.
struct PanelColours: Sendable {
    // Surfaces
    let sidebar = Color.panelGrey(0)
    private static let paleSidebar = UIColor(red: 229 / 255, green: 234 / 255, blue: 236 / 255, alpha: 1)
    let servicesSidebar = Color.adaptive(
        dark: UIColor(red: 26 / 255, green: 30 / 255, blue: 32 / 255, alpha: 1),
        light: paleSidebar)
    let splitSidebar = Color.panelGrey(0.07, light: 0.95)
    let metadataSidebar = Color.adaptive(
        dark: UIColor(red: 0.145, green: 0.157, blue: 0.173, alpha: 1),
        light: paleSidebar)
    private static let darkCard = UIColor(red: 0.11, green: 0.11, blue: 0.118, alpha: 1)
    let metadataBackground = Color.adaptive(dark: darkCard, light: .white)
    let editorBackground = Color(white: 0.098)
    let shareBackground = Color.adaptive(dark: UIColor(white: 0.098, alpha: 1), light: .systemGroupedBackground)
    let card = Color.adaptive(dark: darkCard, light: .systemGroupedBackground)
    var toolsSidebar: Color { card }
    let group = Color.adaptive(dark: UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1), light: .white)
    let field = Color.panelGrey(0.16, light: 0.93)
    let inset = Color.panelGrey(0)
    let control = Color.panelGrey(0.17, light: 0.94)
    let headerControl = Color.adaptive(
        dark: UIColor(red: 0.23, green: 0.23, blue: 0.24, alpha: 1), light: .systemGroupedBackground)
    let floatingControl = Color.panelGrey(0.12, light: 0.99)
    let selectedRow = Color.panelGrey(0.22, light: 0.91)
    let segmentSelection = Color.panelGrey(0.3, light: 0.84)
    let recessed = Color.panelGrey(0).opacity(0.35)
    let glass = Material.ultraThinMaterial
    let scrim = Color.adaptive(dark: UIColor(white: 0, alpha: 0.48), light: UIColor(white: 0, alpha: 0.2))
    let lightScrim = Color.black.opacity(0.4)

    // Lines
    let separator = Color.adaptive(dark: UIColor(white: 1, alpha: 0.16), light: UIColor(white: 0, alpha: 0.094))
    let hairline = Color.panelGrey(0.2, light: 0.9)
    let controlOutline = Color.panelGrey(1).opacity(0.08)
    let disabledAction = Color.panelGrey(0.36, light: 0.85)
    let glassOutline = Color.panelGrey(1).opacity(0.12)
    let indicatorOutline = Color.panelGrey(0.35)
    let thumbnailOutline = Color.panelGrey(0.3)
    let ink = Color.panelGrey(1)

    // Text and icons
    let primaryText = Color.panelGrey(1)
    let secondaryText = Color.adaptive(dark: UIColor(white: 0.56, alpha: 1), light: .secondaryLabel)
    let tertiaryText = Color.panelGrey(0.45, light: 0.62)
    let disabledText = Color.panelGrey(0.4)
    let disabledLabel = Color.panelGrey(1).opacity(0.3)
    let placeholderText = Color.panelGrey(0.35, light: 0.76)
    let sectionCaption = Color.panelGrey(0.55, light: 0.36)
    let quietIcon = Color.panelGrey(0.75)
    let menuIndicator = Color.panelGrey(0.6)
    let mutedIcon = Color.panelGrey(0.5)
    let inactiveGlyph = Color.panelGrey(0.3, light: 0.76)
    let emptyScale = Color.panelGrey(0.2, light: 0.9)
    let grip = Color.panelGrey(0.42)
    let scrubberTrack = Color.panelGrey(0.16, light: 0.93)
    let thumbnailPlaceholder = Color.panelGrey(1).opacity(0.08)

    var accent: Color { Theme.accent.panel }
    let annotationAccent = Theme.accent.annotation
    let swipeAction = Color.blue
    let shareAction = Color(red: 1, green: 170.0 / 255, blue: 0)
    let removeAction = Color(red: 1, green: 120.0 / 255, blue: 0)
}

/// The metronome / tuner / pitch utility panel and the sound tools.
struct UtilityColours: Sendable {
    let background = Color.panelGrey(0.12, light: 1)
    let control = Color.adaptive(dark: UIColor(white: 0.17, alpha: 1),
                                 light: UIColor(red: 238.0 / 255, green: 238.0 / 255, blue: 239.0 / 255, alpha: 1))
    let switcherBackground = Color.panelGrey(0).opacity(0.35)
    let switcherOutline = Color.panelGrey(0.24, light: 0.91)
    let segmentSelection = Color.panelGrey(0.39, light: 1)
    let divider = Color.panelGrey(0.3, light: 0.73)
    let ring = Color.adaptive(dark: UIColor(white: 0.2, alpha: 1), light: .systemGray5)
    let beatIdle = Color.panelGrey(0.145, light: 1)
    let beatFlash = Color.panelGrey(0.3)
    let downbeatFlash = Color.panelGrey(0.4)
    let knob = Color.panelGrey(0, light: 0)
    let knobIndicator = Color.adaptive(dark: UIColor(white: 1, alpha: 0.85), light: UIColor(white: 1, alpha: 0.4))
    let dial = Color.panelGrey(0.19)
    let pointer = Color.panelGrey(0.1)
    let meterTrack = Color.panelGrey(0.32)
    let toggleOn = Color.panelGrey(1)
    let toggleOnText = Color.panelGrey(0)
    let text = Color.panelGrey(1)
    let mutedText = Color.adaptive(dark: UIColor(white: 0.5, alpha: 1), light: .secondaryLabel)
    let captionText = Color.adaptive(dark: UIColor(white: 0.55, alpha: 1), light: .secondaryLabel)
    let hintText = Color.panelGrey(0.6)

    var accent: Color { Theme.accent.utility }
    let inTune = Color.green
}

/// Light capsules floating over the page; system styles so they follow `Theme.chromeScheme`.
struct ChromeColours: Sendable {
    let icon = Color.primary
    let text = Color.primary
    let secondaryText = Color.secondary
    let capsule = Material.regularMaterial
    let capsuleOutline = Color.white.opacity(0.12)
    let divider = Color.primary.opacity(0.12)
    let seekDot = Color.primary.opacity(0.85)
    let seekThumb = Color.white
    let accent = Theme.accent.chrome
}

/// The backdrop behind pages and the text drawn directly on it.
struct ReaderColours: Sendable {
    let text = Color.black
    // A single wash maps black to #100C00 and white to #EEEADE.
    let sepia = Color(.sRGB, red: 16.0 / 33, green: 12.0 / 33, blue: 0, opacity: 33.0 / 255)
    let chromeDim = Color(white: 0.854)

    let backdrop = Color.white
    let backdropUIColor = UIColor.white
}

/// The Display Options overlay.
struct OverlayColours: Sendable {
    let backdrop = Material.thinMaterial
    let header: Color
    let tile: Color
    let tileInk: Color
    let selectedTile: Color
    let selectedTileInk: Color
    let glyphShade = Color.gray

    init(_ shade: Shade) {
        header = shade.grey(0.2)
        tile = shade.grey(0.29)
        tileInk = shade.grey(1)
        selectedTile = shade.grey(0.94)
        selectedTileInk = shade.grey(0)
    }
}

/// The annotation editing bar.
struct AnnotationBarColours: Sendable {
    let background: Color
    let toolRow: Color
    let selection: Color
    let hairline: Color
    let icon: Color
    let grip: Color
    let presetMenuIndicator: Color
    /// Halo behind white ink so a white pen preset stays visible on the bar.
    let lightInkHalo: Color
    let accent = Theme.accent.annotation

    init(_ shade: Shade) {
        background = shade.grey(0.97)
        toolRow = shade.grey(0.937)
        selection = shade.grey(0.83)
        hairline = shade.grey(0.78)
        icon = shade.grey(0)
        grip = shade.grey(0.75)
        presetMenuIndicator = shade.grey(0.55)
        lightInkHalo = shade.grey(0.85)
    }
}

/// Section tints for Settings cards, toggles and icons.
struct SettingsTints: Sendable {
    let general = Color(red: 0.66, green: 0.66, blue: 0.86)
    let navigation = Color(red: 0.90, green: 0.68, blue: 0.74)
    let appearance = Color(red: 0.92, green: 0.66, blue: 0.56)
    let metadata = Color(red: 0.88, green: 0.80, blue: 0.56)
    let annotation = Color(red: 0.74, green: 0.84, blue: 0.62)
    let more = Color(red: 0.69, green: 0.76, blue: 0.83)
}

struct StatusColours: Sendable {
    let destructive = Color.red
    let destructiveText = Color(red: 0.95, green: 0.63, blue: 0.63)
    let synced = Color.green
    let outOfSync = Color.orange
    let recording = Color.red
    let invalid = Color(red: 0.93, green: 0.33, blue: 0.33)
}

/// Paper behind PDF pages, thumbnails and blank templates; constant across schemes.
struct PageColours: Sendable {
    let paper = Color.white
    let transparencyChecker = Color(white: 0.93)
    var paperUIColor: UIColor { .white }
}
