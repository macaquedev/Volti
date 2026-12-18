import SwiftUI

enum SettingsRoute: Hashable {
    case search, midi, about, gestures, shortcuts, controls, menus, theme
    case themePresets, iconWeight, itemMetadata, setlistMetadata
    case sorting, pdfAnnotations, pencil, annotationTools
    case accessibility, linkSize, metronome, appIcon, advanced, restrictions
    case faceGestures, popUpMenus
    case gesture(ReaderGesture)

    var title: String {
        switch self {
        case .search: "Search"
        case .midi: "MIDI"
        case .about: "Volti"
        case .gestures: "Gestures"
        case .gesture(let gesture): gesture.label.capitalized
        case .shortcuts: "Page Turners & Shortcuts"
        case .controls: "Controls"
        case .menus: "Menus"
        case .theme: "Theme"
        case .themePresets: "Presets"
        case .iconWeight: "Icon Weight"
        case .itemMetadata: "Items"
        case .setlistMetadata: "Setlists"
        case .sorting: "Sorting"
        case .pdfAnnotations: "PDF Annotations"
        case .pencil: "Apple Pencil"
        case .annotationTools: "Annotation Tools"
        case .accessibility: "Accessibility"
        case .linkSize: "Link/Button Size"
        case .metronome: "Metronome"
        case .appIcon: "App Icon"
        case .advanced: "Advanced Options"
        case .restrictions: "Restrictions"
        case .faceGestures: "Face Gestures"
        case .popUpMenus: "Pop-Up Menus"
        }
    }
}

struct SettingsPanel: View {
    let initialPage: SettingsPage
    @State private var path: [SettingsRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            SettingsRootPage()
                .environment(\.settingsCardLayout, true)
                .navigationDestination(for: SettingsRoute.self) { route in
                    SettingsSubpage(route: route) { path.removeLast() }
                }
        }
        .tint(Theme.panel.accent)
        .onAppear { if initialPage == .faceGestures { path = [.faceGestures] } }
    }
}

private struct SettingsHeader<Leading: View>: View {
    let title: String
    @ViewBuilder let leading: () -> Leading
    @Environment(ShellModel.self) private var shell

    var body: some View {
        CardHeader(title: title, topInset: 9.5, horizontalInset: 10.5, height: 71, leading: leading) {
            CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22,
                             fill: Theme.panel.headerControl, action: shell.dismissPanel)
                .accessibilityIdentifier("settings.close")
        }
    }
}

struct SettingsSubpage: View {
    let route: SettingsRoute
    let onBack: () -> Void
    @State private var titleOverride: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsHeader(title: titleOverride ?? route.title) {
                CircleIconButton(symbol: "chevron.left", label: "Back", iconSize: 22,
                                 fill: Theme.panel.headerControl, action: onBack)
                    .accessibilityIdentifier("settings.back")
            }
            content
                .environment(\.settingsCardLayout, route.usesCardLayout)
                .onPreferenceChange(SettingsTitleKey.self) { titleOverride = $0 }
        }
        .cardPage()
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .faceGestures: FaceGestureSettingsView()
        case .search: SearchSettingsPage()
        case .midi: MIDIOptionsPage()
        case .about: AboutPage()
        case .gestures: GesturesPage()
        case .gesture(let gesture): GestureActionsPage(gesture)
        case .shortcuts: ShortcutsPage()
        case .controls: ControlsPage()
        case .menus: MenusPage()
        case .theme: ThemePage()
        case .themePresets: ThemePresetsPage()
        case .iconWeight: IconWeightPage()
        case .itemMetadata: ItemMetadataPage()
        case .setlistMetadata: SetlistMetadataPage()
        case .sorting: SortingPage()
        case .pdfAnnotations: PDFAnnotationsPage()
        case .pencil: PencilPage()
        case .annotationTools: AnnotationToolsPage()
        case .accessibility: AccessibilityPage()
        case .linkSize: LinkSizePage()
        case .metronome: MetronomeSettingsPage()
        case .appIcon: AppIconPage()
        case .advanced: AdvancedPage()
        case .restrictions: RestrictionsPage()
        case .popUpMenus: PopUpMenusPage()
        }
    }
}

private extension SettingsRoute {
    var usesCardLayout: Bool {
        switch self {
        case .search, .shortcuts, .about, .popUpMenus, .gestures, .gesture, .faceGestures, .midi, .sorting, .pdfAnnotations, .pencil, .annotationTools,
             .accessibility, .advanced, .linkSize, .metronome, .controls, .menus, .itemMetadata,
             .setlistMetadata, .theme, .themePresets, .iconWeight: true
        default: false
        }
    }
}

private struct SettingsRootPage: View {
    @Environment(ViewingSettings.self) private var settings
    @Environment(AppModel.self) private var app
    @AppStorage(SettingsKeys.splitView) private var splitView = true
    @AppStorage(SettingsKeys.externalAudio) private var externalAudio = false
    @AppStorage(PDFAnnotationVisibility.key) private var pdfMask = PDFAnnotationVisibility.all.rawValue
    @AppStorage(SettingsKeys.exitTwoUp) private var exitTwoUp = false
    @AppStorage(SettingsKeys.variableWidth) private var variableWidth = VariableWidth.low
    @AppStorage(SettingsKeys.flipScope) private var flipScope = FlipScope.setlists
    @State private var showsHelp = false
    @State private var showsReset = false
    @State private var pendingReset: ResetAction?

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 0) {
            SettingsHeader(title: "Settings") {
                HStack(spacing: 4) {
                    ProfilesButton()
                    Button { showsHelp = true } label: {
                        SettingsHeaderIcon(symbol: "questionmark.circle")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Help")
                    .accessibilityIdentifier("settings.help")
                }
                .padding(.horizontal, 4)
                .background(Theme.panel.headerControl, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
            }
            SettingsScroll(bottomPadding: 14) {
                SettingsGroup(header: "General", tint: Theme.settingsTint.general) {
                    SettingsToggleRow(title: "Auto-lock", symbol: "lock", isOn: Binding(get: { !settings.keepAwake }, set: { settings.keepAwake = !$0 }))
                    SettingsLinkRow(title: "Search", symbol: "magnifyingglass", route: SettingsRoute.search)
                    SettingsLinkRow(title: "MIDI", symbol: "circle.dotted", route: SettingsRoute.midi)
                    SettingsLinkRow(title: "Volti", symbol: "checkmark.seal", route: SettingsRoute.about)
                }
                SettingsGroup(header: "Navigation", tint: Theme.settingsTint.navigation) {
                    SettingsToggleRow(title: "Up next", symbol: "binoculars", isOn: $settings.upNext)
                    SettingsLinkRow(title: "Gestures", symbol: "hand.point.up.left", route: SettingsRoute.gestures)
                    SettingsLinkRow(title: "Page turners & shortcuts", symbol: "command", route: SettingsRoute.shortcuts)
                    SettingsPickerRow(
                        title: "Page transitions", symbol: "rectangle.on.rectangle",
                        options: PageTransition.allCases.map { ($0, $0.title) }, selection: $settings.pageTransition, menuAtValue: true)
                    SettingsPickerRow(
                        title: "Flip between scores", symbol: "text.line.first.and.arrowtriangle.forward",
                        options: FlipScope.allCases.map { ($0, $0.title) },
                        selection: Binding(get: { flipScope }, set: { flipScope = $0; settings.flipBetweenScores = $0 != .off }),
                        menuAtValue: true)
                    SettingsPickerRow(
                        title: "Page advance", symbol: "rectangle.split.2x1",
                        options: PageAdvance.allCases.map { ($0, $0.title) }, selection: $settings.pageAdvance, menuAtValue: true)
                }
                SettingsGroup(header: "Appearance", tint: Theme.settingsTint.appearance) {
                    SettingsToggleRow(title: "Show status bar", symbol: "macwindow", isOn: $settings.showStatusBar)
                    SettingsToggleRow(title: "Split view", symbol: "sidebar.left", isOn: Binding(
                        get: { splitView },
                        set: { value in
                            splitView = value
                            app.shell.dismissPanel()
                        }))
                    SettingsLinkRow(title: "Controls", symbol: "slider.horizontal.below.rectangle", route: SettingsRoute.controls)
                    SettingsLinkRow(title: "Menus", symbol: "list.bullet.rectangle", route: SettingsRoute.menus)
                    SettingsLinkRow(title: "Theme", symbol: "paintpalette", route: SettingsRoute.theme)
                }
                SettingsGroup(header: "Metadata", tint: Theme.settingsTint.metadata) {
                    SettingsToggleRow(title: "Use external audio", symbol: "hifispeaker", isOn: $externalAudio)
                    SettingsLinkRow(title: "Sorting", symbol: "list.number", route: SettingsRoute.sorting)
                    SettingsLinkRow(title: "PDF annotations", symbol: "doc.richtext", value: pdfMask == 0 ? "Off" : "On", route: SettingsRoute.pdfAnnotations)
                }
                SettingsGroup(header: "Annotation", tint: Theme.settingsTint.annotation) {
                    SettingsToggleRow(title: "Exit two-up mode", symbol: "1.magnifyingglass", isOn: $exitTwoUp)
                    SettingsLinkRow(title: "Apple Pencil", symbol: "applepencil", route: SettingsRoute.pencil)
                    SettingsLinkRow(title: "Annotation tools", symbol: "pencil.and.ruler", route: SettingsRoute.annotationTools)
                    SettingsPickerRow(
                        title: "Variable width", symbol: "scribble.variable",
                        options: VariableWidth.allCases.map { ($0, $0.title) }, selection: $variableWidth, menuAtValue: true)
                }
                SettingsGroup(header: "More", tint: Theme.settingsTint.more) {
                    SettingsLinkRow(title: "Accessibility", symbol: "person", route: SettingsRoute.accessibility)
                    SettingsLinkRow(title: "App icon", symbol: "app", route: SettingsRoute.appIcon)
                    SettingsLinkRow(title: "Advanced options", symbol: "slowmo", route: SettingsRoute.advanced)
                    SettingsLinkRow(title: "Restrictions", symbol: "lock.shield", value: Restrictions.anyEnabled ? "On" : "Off", route: SettingsRoute.restrictions)
                    SettingsButtonRow(title: "Reset", symbol: "xmark.circle", value: "Reset\u{2026}") { showsReset = true }
                }
            }
        }
        .cardPage()
        .fullScreenCover(isPresented: $showsHelp) { GuidePage(tool: .settings) }
        .confirmationDialog("Reset", isPresented: $showsReset, titleVisibility: .visible) {
            ForEach(ResetAction.allCases, id: \.self) { action in
                Button(action.rawValue) { pendingReset = action }
            }
        }
        .alert("Are you sure?", isPresented: Binding(
            get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }
        ), presenting: pendingReset) { action in
            Button(action.rawValue, role: .destructive) {
                switch action {
                case .settings: settings.resetToDefaults()
                case .stamps:
                    if !CustomStamps.shared.resetOrder() { app.errorMessage = "Couldn’t reset the stamp order." }
                case .drawing: SettingsReset.drawingPresets()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in Text(action.detail) }
    }

    private enum ResetAction: String, CaseIterable {
        case settings = "Reset Settings"
        case stamps = "Reset Stamps"
        case drawing = "Reset Drawing Presets"

        var detail: String {
            switch self {
            case .settings: "Reset settings for the current profile? Your scores, setlists and bookmarks will stay unchanged."
            case .stamps: "Restore the original stamp order? Your custom stamps will appear after the built-in stamps."
            case .drawing: "Replace your drawing presets with the default tools? Your annotations will stay unchanged."
            }
        }
    }
}

