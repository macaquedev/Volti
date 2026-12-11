import SwiftUI

enum SettingsRoute: Hashable {
    case search, midi, about, gestures, shortcuts, controls, menus, theme
    case sorting, pdfAnnotations, pencil, annotationTools
    case accessibility, appIcon, advanced, restrictions
    case faceGestures, profiles, help

    var title: String {
        switch self {
        case .search: "Search"
        case .midi: "MIDI"
        case .about: "Volti"
        case .gestures: "Gestures"
        case .shortcuts: "Page Turners & Shortcuts"
        case .controls: "Controls"
        case .menus: "Menus"
        case .theme: "Theme"
        case .sorting: "Sorting"
        case .pdfAnnotations: "PDF Annotations"
        case .pencil: "Apple Pencil"
        case .annotationTools: "Annotation Tools"
        case .accessibility: "Accessibility"
        case .appIcon: "App Icon"
        case .advanced: "Advanced Options"
        case .restrictions: "Restrictions"
        case .faceGestures: "Face Gestures"
        case .profiles: "Profiles"
        case .help: "Help"
        }
    }
}

struct SettingsPanel: View {
    let initialPage: SettingsPage
    @State private var path: [SettingsRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            SettingsRootPage(path: $path)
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
        CardHeader(title: title, leading: leading) {
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                .accessibilityIdentifier("settings.close")
        }
    }
}

struct SettingsSubpage: View {
    let route: SettingsRoute
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SettingsHeader(title: route.title) {
                CircleIconButton(symbol: "chevron.left", label: "Back", action: onBack)
                    .accessibilityIdentifier("settings.back")
            }
            content
        }
        .cardPage()
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .faceGestures: FaceGestureSettingsView()
        case .search: SearchSettingsPage()
        case .midi: MIDISettingsPage()
        case .about: AboutPage()
        case .gestures: GesturesPage()
        case .shortcuts: ShortcutsPage()
        case .controls: ControlsPage()
        case .menus: MenusPage()
        case .theme: ThemePage()
        case .sorting: SortingPage()
        case .pdfAnnotations: PDFAnnotationsPage()
        case .pencil: PencilPage()
        case .annotationTools: AnnotationToolsPage()
        case .accessibility: AccessibilityPage()
        case .appIcon: AppIconPage()
        case .advanced: AdvancedPage()
        case .restrictions: RestrictionsPage()
        case .profiles: ProfilesPage()
        case .help: HelpPage()
        }
    }
}

private struct SettingsRootPage: View {
    @Binding var path: [SettingsRoute]
    @Environment(ViewingSettings.self) private var settings
    @Environment(ShellModel.self) private var shell
    @AppStorage(SettingsKeys.splitView) private var splitView = true
    @AppStorage(SettingsKeys.externalAudio) private var externalAudio = false
    @AppStorage(SettingsKeys.pdfAnnotations) private var pdfAnnotations = true
    @AppStorage(SettingsKeys.exitTwoUp) private var exitTwoUp = false
    @AppStorage(SettingsKeys.variableWidth) private var variableWidth = VariableWidth.low
    @AppStorage(SettingsKeys.flipScope) private var flipScope = FlipScope.setlists
    @AppStorage(SettingsKeys.pageAdvance) private var pageAdvance = PageAdvance.visiblePages
    @State private var confirmingReset = false

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 0) {
            SettingsHeader(title: "Settings") {
                HStack(spacing: 4) {
                    headerIcon("person.crop.circle", label: "Profiles", route: .profiles)
                    headerIcon("questionmark.circle", label: "Help", route: .help)
                }
                .padding(.horizontal, 4)
                .background(Theme.panel.control, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
            }
            SettingsScroll {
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
                        options: PageTransition.allCases.map { ($0, $0.shortTitle) }, selection: $settings.pageTransition)
                    SettingsPickerRow(
                        title: "Flip between scores", symbol: "text.line.first.and.arrowtriangle.forward",
                        options: FlipScope.allCases.map { ($0, $0.title) },
                        selection: Binding(get: { flipScope }, set: { flipScope = $0; settings.flipBetweenScores = $0 != .off }))
                    SettingsPickerRow(
                        title: "Page advance", symbol: "rectangle.split.2x1",
                        options: PageAdvance.allCases.map { ($0, $0.title) }, selection: $pageAdvance)
                }
                SettingsGroup(header: "Appearance", tint: Theme.settingsTint.appearance) {
                    SettingsToggleRow(title: "Show status bar", symbol: "macwindow", isOn: $settings.showStatusBar)
                    SettingsToggleRow(title: "Split view", symbol: "sidebar.left", isOn: $splitView)
                    SettingsLinkRow(title: "Controls", symbol: "slider.horizontal.below.rectangle", route: SettingsRoute.controls)
                    SettingsLinkRow(title: "Menus", symbol: "list.bullet.rectangle", route: SettingsRoute.menus)
                    SettingsLinkRow(title: "Theme", symbol: "paintpalette", route: SettingsRoute.theme)
                }
                SettingsGroup(header: "Metadata", tint: Theme.settingsTint.metadata) {
                    SettingsToggleRow(title: "Use external audio", symbol: "hifispeaker", isOn: $externalAudio)
                    SettingsLinkRow(title: "Sorting", symbol: "list.number", route: SettingsRoute.sorting)
                    SettingsLinkRow(title: "PDF annotations", symbol: "doc.richtext", value: pdfAnnotations ? "On" : "Off", route: SettingsRoute.pdfAnnotations)
                }
                SettingsGroup(header: "Annotation", tint: Theme.settingsTint.annotation) {
                    SettingsToggleRow(title: "Exit two-up mode", symbol: "1.magnifyingglass", isOn: $exitTwoUp)
                    SettingsLinkRow(title: "Apple Pencil", symbol: "applepencil", route: SettingsRoute.pencil)
                    SettingsLinkRow(title: "Annotation tools", symbol: "pencil.and.ruler", route: SettingsRoute.annotationTools)
                    SettingsPickerRow(
                        title: "Variable width", symbol: "scribble.variable",
                        options: VariableWidth.allCases.map { ($0, $0.title) }, selection: $variableWidth)
                }
                SettingsGroup(header: "More", tint: Theme.settingsTint.more) {
                    SettingsLinkRow(title: "Accessibility", symbol: "person", route: SettingsRoute.accessibility)
                    SettingsLinkRow(title: "App icon", symbol: "app", route: SettingsRoute.appIcon)
                    SettingsLinkRow(title: "Advanced options", symbol: "slowmo", route: SettingsRoute.advanced)
                    SettingsLinkRow(title: "Restrictions", symbol: "lock.shield", value: Restrictions.anyEnabled ? "On" : "Off", route: SettingsRoute.restrictions)
                    SettingsButtonRow(title: "Reset", symbol: "xmark.circle", value: "Reset\u{2026}") { confirmingReset = true }
                }
            }
        }
        .cardPage()
        .confirmationDialog("Reset all settings to their defaults?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Settings", role: .destructive) { settings.resetToDefaults() }
        } message: {
            Text("Your scores, setlists and bookmarks are not affected.")
        }
    }

    private func headerIcon(_ symbol: String, label: String, route: SettingsRoute) -> some View {
        Button { path.append(route) } label: {
            Image(systemName: symbol)
                .font(.system(size: 21))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("settings.\(label.lowercased())")
    }
}

extension PageTransition {
    var shortTitle: String {
        switch self {
        case .none: "None"
        case .slide: "Slide"
        case .fade: "Fade"
        case .curl: "Curl"
        }
    }
}
