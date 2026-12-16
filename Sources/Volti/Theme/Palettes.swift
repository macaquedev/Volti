import SwiftUI

struct AccentPalette: Sendable {
    /// App tint, active tab, checkmarks in system menus.
    let chrome: Color
    /// Selections, buttons and icons inside panels and sidebars.
    let panel: Color
    /// Metronome, tuner and pitch pipe.
    let utility: Color
    /// Annotation bar and layers.
    let annotation: Color

    static let forScoreBlue = AccentPalette(
        chrome: Color(red: 0.12, green: 0.64, blue: 0.78),
        panel: Color(red: 0.31, green: 0.67, blue: 0.87),
        utility: Color(red: 0.31, green: 0.69, blue: 0.89),
        annotation: Color(red: 0.11, green: 0.6, blue: 0.86))

    static func uniform(_ colour: Color) -> AccentPalette {
        AccentPalette(chrome: colour, panel: colour, utility: colour, annotation: colour)
    }
}

/// Sidebars, menus, cards, sheets and the layers panel.
struct PanelColours: Sendable {
    // Surfaces
    let sidebar: Color
    let splitSidebar: Color
    let metadataSidebar: Color
    let toolsSidebar: Color
    let card: Color
    let group: Color
    let field: Color
    let inset: Color
    let control: Color
    let floatingControl: Color
    let selectedRow: Color
    let segmentSelection: Color
    let recessed: Color
    let glass = Material.ultraThinMaterial
    let scrim = Color.black.opacity(0.5)
    let lightScrim = Color.black.opacity(0.4)

    // Lines
    let separator: Color
    let hairline: Color
    let controlOutline: Color
    let glassOutline: Color
    let indicatorOutline: Color
    let thumbnailOutline: Color
    /// The panel's foreground ink, for one-off outlines at a chosen opacity.
    let ink: Color

    // Text and icons
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let disabledText: Color
    let disabledLabel: Color
    let placeholderText: Color
    let sectionCaption: Color
    let quietIcon: Color
    let menuIndicator: Color
    let mutedIcon: Color
    let inactiveGlyph: Color
    let emptyScale: Color
    let grip: Color
    let scrubberTrack: Color
    let thumbnailPlaceholder: Color

    let accent = Theme.accent.panel
    let annotationAccent = Theme.accent.annotation
    let swipeAction = Color.blue
    let removeAction = Color.orange

    init(_ shade: Shade) {
        sidebar = shade.grey(0)
        splitSidebar = shade.grey(0.07)
        metadataSidebar = shade.rgb(0.145, 0.157, 0.173)
        toolsSidebar = shade.grey(0.11)
        card = shade.rgb(0.11, 0.11, 0.118)
        group = shade.rgb(0.17, 0.17, 0.18)
        field = shade.grey(0.16)
        inset = shade.grey(0)
        control = shade.grey(0.17)
        floatingControl = shade.grey(0.12)
        selectedRow = shade.grey(0.22)
        segmentSelection = shade.grey(0.3)
        recessed = shade.wash(0.35)

        separator = shade.ink(0.16)
        hairline = shade.grey(0.2)
        controlOutline = shade.ink(0.08)
        glassOutline = shade.ink(0.12)
        indicatorOutline = shade.grey(0.35)
        thumbnailOutline = shade.grey(0.3)
        ink = shade.ink(1)

        primaryText = shade.grey(1)
        secondaryText = shade.grey(0.56)
        tertiaryText = shade.grey(0.45)
        disabledText = shade.grey(0.4)
        disabledLabel = shade.ink(0.3)
        placeholderText = shade.grey(0.35)
        sectionCaption = shade.grey(0.55)
        quietIcon = shade.grey(0.75)
        menuIndicator = shade.grey(0.6)
        mutedIcon = shade.grey(0.5)
        inactiveGlyph = shade.grey(0.3)
        emptyScale = shade.grey(0.2)
        grip = shade.grey(0.42)
        scrubberTrack = shade.grey(0.16)
        thumbnailPlaceholder = shade.ink(0.08)
    }
}

/// The metronome / tuner / pitch utility panel and the sound tools.
struct UtilityColours: Sendable {
    let background: Color
    let control: Color
    let switcherBackground: Color
    let switcherOutline: Color
    let segmentSelection: Color
    let divider: Color
    let ring: Color
    let beatIdle: Color
    let beatFlash: Color
    let downbeatFlash: Color
    let knob: Color
    let knobIndicator: Color
    let dial: Color
    let pointer: Color
    let meterTrack: Color
    let toggleOn: Color
    let toggleOnText: Color
    let text: Color
    let mutedText: Color
    let captionText: Color
    let hintText: Color

    let accent = Theme.accent.utility
    let inTune = Color.green

    init(_ shade: Shade) {
        background = shade.grey(0.12)
        control = shade.grey(0.17)
        switcherBackground = shade.wash(0.35)
        switcherOutline = shade.grey(0.24)
        segmentSelection = shade.grey(0.39)
        divider = shade.grey(0.3)
        ring = shade.grey(0.2)
        beatIdle = shade.grey(0.145)
        beatFlash = shade.grey(0.3)
        downbeatFlash = shade.grey(0.4)
        knob = shade.grey(0)
        knobIndicator = shade.ink(0.85)
        dial = shade.grey(0.19)
        pointer = shade.grey(0.1)
        meterTrack = shade.grey(0.32)
        toggleOn = shade.grey(1)
        toggleOnText = shade.grey(0)
        text = shade.grey(1)
        mutedText = shade.grey(0.5)
        captionText = shade.grey(0.55)
        hintText = shade.grey(0.6)
    }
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
    let activeTabText = Color.white
    let accent = Theme.accent.chrome
}

/// The backdrop behind pages and the text drawn directly on it.
struct ReaderColours: Sendable {
    let text = Color.white
    let sepia = Color(red: 0.96, green: 0.86, blue: 0.68)
    let chromeDim = Color(white: 217.0 / 255.0)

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
    let more = Color(white: 0.88)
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
