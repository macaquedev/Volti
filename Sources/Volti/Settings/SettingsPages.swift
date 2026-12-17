import SwiftUI

enum SettingsKeys {
    static let autoHideControls = "setting.autoHideControls"
    static let bestFitControls = "setting.bestFitControls"
    static let splitView = "setting.splitView"
    static let fullscreenMenus = "setting.fullscreenMenus"
    static let popUpMenus = "setting.popUpMenus"
    static let gestureSwipe = "setting.gesture.swipe"
    static let gestureTap = "setting.gesture.tap"
    static let gestureDoubleTap = "setting.gesture.doubleTap"
    static let gestureUndo = "setting.gesture.undo"
    static let gestureRedo = "setting.gesture.redo"
    static let gestureShowSidebar = "setting.gesture.showSidebar"
    static let gestureTopCorners = "setting.gesture.topCorners"
    static let externalAudio = "setting.useExternalAudio"
    static let interactiveNotes = "setting.pdfAuthorNotes"
    static let ignoreSetlistArticles = "setting.sortSetlistsIgnoringArticles"
    static let ignoreCategoryArticles = "setting.sortCategoriesIgnoringArticles"
    static let showBookmarks = "setting.showBookmarksInLibrary"
    static let exitTwoUp = "setting.exitTwoUpToAnnotate"
    static let variableWidth = "setting.variableWidth"
    static let flipScope = "setting.flipScope"
    static let ignoreArticles = "setting.sortIgnoringArticles"
    static let restrictDeleting = "restriction.deleting"
    static let restrictMetadata = "restriction.metadata"
    static let restrictSettings = "restriction.settings"
    static let pencilAutoAnnotate = "setting.pencilAutoEnter"
    static let preventFingerDrawing = "setting.preventFingerDrawing"
    static let contextualMenus = "setting.contextualMenus"
    static let renamePDFs = "setting.renamePDFWithTitle"
    static let automaticFetch = "setting.automaticFetch"
    static let reflow = "setting.reflow"
    static let legacyNotes = "setting.legacyNotes"
    static let gradient = "setting.gradientEffect"
    static let systemAudio = "setting.systemAudio"
    static let playbackControls = "setting.playbackControls"
    static let annotationAutosave = "setting.annotationAutosave"
    static let experimentalWidth = "setting.experimentalWidth"

    static var savesAnnotationsAutomatically: Bool {
        UserDefaults.standard.object(forKey: annotationAutosave) as? Bool ?? true
    }

    static var renamesEditedPDFs: Bool {
        UserDefaults.standard.object(forKey: renamePDFs) as? Bool ?? true
    }
}

enum FlipScope: String, CaseIterable {
    case off, setlists, always

    var title: String {
        switch self {
        case .off: "Off"
        case .setlists: "Setlists"
        case .always: "Always"
        }
    }

    static var current: FlipScope {
        UserDefaults.standard.string(forKey: SettingsKeys.flipScope).flatMap(FlipScope.init) ?? .setlists
    }

    /// Scores opened outside a setlist flip through `scores` only when flipping is set to Always.
    static func browsingQueue(_ scores: [Score]) -> [Score] {
        current == .always ? scores : []
    }
}

enum VariableWidth: String, CaseIterable {
    case off, low, medium, high

    var title: String { rawValue.capitalized }
}

enum Restrictions {
    static var anyEnabled: Bool {
        [SettingsKeys.restrictDeleting, SettingsKeys.restrictMetadata, SettingsKeys.restrictSettings]
            .contains { UserDefaults.standard.bool(forKey: $0) }
    }

    static var preventsDeleting: Bool { UserDefaults.standard.bool(forKey: SettingsKeys.restrictDeleting) }
    static var preventsMetadataEditing: Bool { UserDefaults.standard.bool(forKey: SettingsKeys.restrictMetadata) }
}

struct AboutPage: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Settings") {
                SettingsLinkRow(title: "Pop-up menus", route: SettingsRoute.popUpMenus)
                SettingsLinkRow(title: "Face gestures", route: SettingsRoute.faceGestures)
            }
            SettingsGroup(footer: "Volti is free and open source. Every feature is included; there is no subscription. Music symbols use the Bravura and Leland fonts, licensed under the SIL Open Font License 1.1.") {
                LabeledContent("Version", value: version).modifier(SettingsRowFrame(hasIcon: false))
                LabeledContent("Licence", value: "Open source").modifier(SettingsRowFrame(hasIcon: false))
            }
        }
    }
}

enum DoubleTapAction: String, CaseIterable {
    case off, showViewOptions, toggleNavigationBar

    var title: String {
        switch self {
        case .off: "Off"
        case .showViewOptions: "Show view options"
        case .toggleNavigationBar: "Toggle navigation bar"
        }
    }
}

/// Preserve the shortcut identifiers used by existing profiles. Opening the
/// metronome menu is distinct from starting or stopping the metronome.
enum GestureAction: Hashable {
    case off, ask, metronome, toggleMultiPage
    case shortcut(ShortcutAction)

    init(rawValue: String) {
        switch rawValue {
        case "ask": self = .ask
        case "metronome": self = .metronome
        case "toggleMultiPage": self = .toggleMultiPage
        default: self = ShortcutAction(rawValue: rawValue).map(Self.shortcut) ?? .off
        }
    }

    var rawValue: String {
        switch self {
        case .off: ""
        case .ask: "ask"
        case .metronome: "metronome"
        case .toggleMultiPage: "toggleMultiPage"
        case .shortcut(let action): action.rawValue
        }
    }

    var title: String {
        switch self {
        case .off: "Off"
        case .ask: "Ask"
        case .metronome: "Metronome"
        case .toggleMultiPage: "Toggle multi-page mode"
        case .shortcut(let action): action.title.prefix(1) + action.title.dropFirst().lowercased()
        }
    }

    var symbol: String {
        switch self {
        case .off: "xmark"
        case .ask: "bubble.middle.bottom"
        case .metronome: ShortcutAction.toggleMetronome.symbol
        case .toggleMultiPage: "rectangle.split.2x1"
        case .shortcut(let action): action.symbol
        }
    }

    var isAvailable: Bool {
        if case .shortcut(let action) = self { return action.isAvailable }
        return true
    }
}

enum ReaderGesture: String, CaseIterable {
    case twoTap, threeTap, hold, twoHold, threeHold

    var key: String { "setting.gesture." + rawValue }

    // Profile resets remove the key. A row opened with an override must
    // fall back to the same default as the reader when that happens.
    var defaultValue: String { self == .hold ? ShortcutAction.annotate.rawValue : "" }

    var selection: GestureAction {
        GestureAction(rawValue: UserDefaults.standard.string(forKey: key) ?? defaultValue)
    }

    var groups: [(header: String, actions: [GestureAction])] {
        let tools: [GestureAction] = [.shortcut(.annotate), .shortcut(.links), .shortcut(.buttons),
                                      .shortcut(.rearrange), .shortcut(.crop)]
        if self == .hold {
            return [
                ("Actions", [.ask, .shortcut(.search), .shortcut(.metadata)]),
                ("Tools", tools + [.shortcut(.pitch), .shortcut(.tuner), .shortcut(.piano), .shortcut(.perform)])
            ]
        }
        return [
            ("Menus", [.shortcut(.scores), .shortcut(.bookmarks), .shortcut(.setlists), .shortcut(.metadata),
                       .shortcut(.search), .metronome, .shortcut(.pitch), .shortcut(.tuner), .shortcut(.tools)]),
            ("Navigation", [.shortcut(.partialTurns), .toggleMultiPage, .shortcut(.previousScore),
                            .shortcut(.nextScore), .shortcut(.newTab), .shortcut(.previousTab),
                            .shortcut(.nextTab), .shortcut(.goBack), .shortcut(.nowPlaying), .shortcut(.showInLibrary)]),
            ("Audio", [.shortcut(.playAudio), .shortcut(.pauseAudio), .shortcut(.rewindAudio)]),
            ("Actions", [.shortcut(.toggleMetronome), .shortcut(.toggleTracking), .shortcut(.newBookmark),
                         .shortcut(.flagPage), .shortcut(.importScores), .shortcut(.share)]),
            ("Tools", tools + [.shortcut(.piano), .shortcut(.record), .shortcut(.perform), .shortcut(.cue)])
        ]
    }

    var label: String {
        switch self {
        case .twoTap: "Two finger single tap"
        case .threeTap: "Three finger single tap"
        case .hold: "Tap and hold"
        case .twoHold: "Tap and hold with two fingers"
        case .threeHold: "Tap and hold with three fingers"
        }
    }

    var icon: GestureIcon {
        switch self {
        case .twoTap: .twoTap
        case .threeTap: .threeTap
        case .hold: .hold
        case .twoHold: .twoHold
        case .threeHold: .threeHold
        }
    }
}

private struct GestureLink: View {
    let gesture: ReaderGesture
    @AppStorage private var selection: String

    init(_ gesture: ReaderGesture) {
        self.gesture = gesture
        _selection = AppStorage(wrappedValue: gesture.defaultValue, gesture.key)
    }

    var body: some View {
        SettingsLinkRow(title: gesture.label, gestureIcon: gesture.icon,
                        value: GestureAction(rawValue: selection).title, route: SettingsRoute.gesture(gesture))
    }
}

private struct GestureActionIcon: View {
    let action: GestureAction
    @Environment(\.settingsTint) private var tint

    var body: some View {
        glyph
            .font(.system(size: 24))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch action {
        case .shortcut(.scores):
            HalfNoteShape(weight: .bold)
                .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 13.5, height: 25)
        case .shortcut(.setlists):
            VStack(spacing: 6) {
                ForEach(0..<3) { _ in Capsule().frame(width: 24, height: 2) }
            }
        case .shortcut(.partialTurns):
            RoundedRectangle(cornerRadius: 2)
                .stroke(lineWidth: 2)
                .frame(width: 20, height: 20)
                .overlay { Capsule().frame(width: 27, height: 2).rotationEffect(.degrees(-45)) }
        case .shortcut(.annotate):
            Image(systemName: "scribble.variable")
        case .shortcut(.rearrange):
            VStack(spacing: 2) {
                ForEach(0..<2) { _ in
                    HStack(spacing: 2) {
                        ForEach(0..<3) { _ in
                            RoundedRectangle(cornerRadius: 1.5).strokeBorder(lineWidth: 1.5)
                                .frame(width: 7, height: 10)
                        }
                    }
                }
            }
        case .shortcut(.piano):
            Image(systemName: "pianokeys")
        case .shortcut(.rewindAudio):
            Image(systemName: "backward.circle")
        default:
            Image(systemName: action.symbol)
        }
    }
}

struct GestureActionsPage: View {
    let gesture: ReaderGesture
    @AppStorage private var selection: String

    init(_ gesture: ReaderGesture) {
        self.gesture = gesture
        _selection = AppStorage(wrappedValue: gesture.defaultValue, gesture.key)
    }

    var body: some View {
        SettingsScroll(indicators: .automatic) {
            SettingsGroup(tint: Theme.settingsTint.navigation) { row(.off) }
                .padding(.top, 9)
            ForEach(gesture.groups, id: \.header) { group in
                SettingsGroup(header: group.header, tint: Theme.settingsTint.navigation) {
                    ForEach(group.actions, id: \.self) { action in row(action) }
                }
            }
        }
    }

    private func row(_ action: GestureAction) -> some View {
        SettingsCheckRow(isOn: Binding(
            get: { GestureAction(rawValue: selection) == action },
            set: { if $0 { selection = action.rawValue } }
        ), hasIcon: true) {
            HStack(spacing: 15) {
                GestureActionIcon(action: action)
                Text(action.title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            }
        }
        .disabled(!action.isAvailable)
        .opacity(action.isAvailable ? 1 : 0.35)
        .accessibilityIdentifier("settings.gesture.\(gesture.rawValue).\(action == .off ? "off" : action.rawValue)")
    }
}

struct GesturesPage: View {
    @AppStorage(SettingsKeys.gestureSwipe) private var swipe = true
    @AppStorage(SettingsKeys.gestureTap) private var tap = true
    @AppStorage(SettingsKeys.gestureDoubleTap) private var doubleTap = DoubleTapAction.showViewOptions
    @AppStorage(SettingsKeys.gestureUndo) private var undo = false
    @AppStorage(SettingsKeys.gestureRedo) private var redo = false
    @AppStorage(SettingsKeys.gestureShowSidebar) private var showSidebar = true
    @AppStorage(SettingsKeys.gestureTopCorners) private var topCorners = false

    var body: some View {
        SettingsScroll(indicators: .automatic) {
            SettingsGroup(header: "Navigation", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Swipe", gestureIcon: .swipe, isOn: $swipe)
                SettingsToggleRow(title: "Tap", gestureIcon: .tap, isOn: $tap)
            }
            SettingsGroup(header: "General", tint: Theme.settingsTint.navigation) {
                SettingsPickerRow(
                    title: "Double tap", gestureIcon: .doubleTap,
                    options: DoubleTapAction.allCases.map { ($0, $0.title) }, selection: $doubleTap)
                ForEach(ReaderGesture.allCases, id: \.self) { GestureLink($0) }
            }
            SettingsGroup(header: "Annotation mode", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Undo", gestureIcon: .twoTap, isOn: $undo)
                SettingsToggleRow(title: "Redo", gestureIcon: .threeTap, isOn: $redo)
            }
            SettingsGroup(header: "Split View", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Show sidebar", gestureIcon: .sidebar, isOn: $showSidebar)
            }
            SettingsGroup(
                header: "Shortcuts",
                footer: "Tap the top left or right corner of the page to access the last-used item on that side of the toolbar",
                tint: Theme.settingsTint.navigation
            ) {
                SettingsToggleRow(title: "Top corners", gestureIcon: .tap, isOn: $topCorners)
            }
        }
    }
}

struct SortingPage: View {
    @AppStorage(SettingsKeys.showBookmarks) private var showBookmarks = true
    @AppStorage(SettingsKeys.ignoreArticles) private var items = true
    @AppStorage(SettingsKeys.ignoreSetlistArticles) private var setlists = true
    @AppStorage(SettingsKeys.ignoreCategoryArticles) private var categories = true

    var body: some View {
        SettingsScroll {
            SettingsGroup(tint: Theme.settingsTint.metadata) {
                SettingsToggleRow(title: "Show bookmarks in library", isOn: $showBookmarks)
            }
            .padding(.top, 8)
            SettingsGroup(header: "Smart sorting",
                          footer: "Smart sorting ignores certain words like “the”, “an” and “a”.",
                          tint: Theme.settingsTint.metadata) {
                SettingsCheckRow(title: "Items", isOn: $items)
                SettingsCheckRow(title: "Setlists", isOn: $setlists)
                SettingsCheckRow(title: "Categories", isOn: $categories)
            }
        }
    }
}

struct PDFAnnotationsPage: View {
    @AppStorage(PDFAnnotationVisibility.key) private var mask = PDFAnnotationVisibility.all.rawValue
    @AppStorage(SettingsKeys.interactiveNotes) private var interactive = false

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Visible", tint: Theme.settingsTint.metadata) {
                option("Drawings", .drawings)
                option("Hyperlinks", .hyperlinks)
                option("Text", .text)
                option("Shapes", .shapes)
                option("Markup", .markup)
                option("Other", .other)
            }
            SettingsGroup(header: "Interactive", tint: Theme.settingsTint.metadata) {
                SettingsCheckRow(title: "Author’s notes", isOn: $interactive)
            }
        }
    }

    private func option(_ title: String, _ kind: PDFAnnotationVisibility) -> some View {
        SettingsCheckRow(title: title, isOn: Binding(
            get: { PDFAnnotationVisibility(rawValue: mask).contains(kind) },
            set: { mask = $0 ? mask | kind.rawValue : mask & ~kind.rawValue }))
    }
}

struct AccessibilityPage: View {
    @AppStorage(ExternalDragDrop.key) private var dragDrop = true
    @AppStorage(SettingsKeys.reflow) private var reflow = false
    @AppStorage("setting.textSegments") private var textSegments = false
    private var links = LinkSizePreference()

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "System", tint: Theme.settingsTint.more) {
                SettingsToggleRow(title: "Drag and drop", isOn: $dragDrop)
            }
            SettingsGroup(header: "Interface", tint: Theme.settingsTint.more) {
                SettingsToggleRow(title: "Reflow", isOn: $reflow)
                SettingsLinkRow(title: "Link/button size", value: links.selection.title, route: SettingsRoute.linkSize)
                SettingsPickerRow(title: "Segmented controls", options: [(false, "Show icons"), (true, "Text only")],
                                  selection: $textSegments)
            }
            SettingsGroup(header: "Utilities", tint: Theme.settingsTint.more) {
                SettingsLinkRow(title: "Metronome", route: SettingsRoute.metronome)
            }
        }
    }
}

struct AppIconPage: View {
    var body: some View {
        SettingsScroll {
            SettingsGroup(footer: "Alternate app icons are not available in this build.") {
                HStack {
                    SettingsLabel(title: "Default", symbol: "app")
                    Spacer()
                    Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent)
                }
                .padding(.horizontal, 20)
                .frame(minHeight: 52)
            }
        }
    }
}

struct AdvancedPage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(SettingsKeys.gradient) private var gradient = false
    @AppStorage(SettingsKeys.systemAudio) private var systemAudio = false
    @AppStorage(SettingsKeys.playbackControls) private var playbackControls = false
    @AppStorage(SettingsKeys.renamePDFs) private var renamePDFs = true
    @AppStorage(SettingsKeys.automaticFetch) private var automaticFetch = false
    @AppStorage(SettingsKeys.annotationAutosave) private var saveAutomatically = true
    @AppStorage(SettingsKeys.experimentalWidth) private var experimentalWidth = false
    @AppStorage(SettingsKeys.legacyNotes) private var legacyNotes = false

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "General", tint: Theme.settingsTint.more) {
                SettingsPickerRow(title: "Page turn direction",
                                  options: [(false, "Left to right"), (true, "Right to left")],
                                  selection: $settings.rightToLeft)
                SettingsToggleRow(title: "Gradient effect", isOn: $gradient)
            }
            SettingsGroup(header: "Audio", tint: Theme.settingsTint.more) {
                SettingsToggleRow(title: "Use system audio engine", isOn: $systemAudio)
                SettingsToggleRow(title: "Always show playback controls", isOn: $playbackControls)
            }
            SettingsGroup(header: "Metadata", tint: Theme.settingsTint.more) {
                SettingsToggleRow(title: "Rename pdf files after editing score titles", isOn: $renamePDFs)
                SettingsToggleRow(title: "Automatic fetching for new files", isOn: $automaticFetch)
            }
            SettingsGroup(header: "Annotation mode", tint: Theme.settingsTint.more) {
                SettingsToggleRow(title: "Save automatically", isOn: $saveAutomatically)
                SettingsPickerRow(title: "Variable width",
                                  options: [(false, "Original"), (true, "Experimental")],
                                  selection: $experimentalWidth)
            }
            SettingsGroup(header: "Legacy features", footer: "Visit forscore.co/legacy to learn more.",
                          tint: Theme.settingsTint.more) {
                Toggle(isOn: $legacyNotes) {
                    HStack(spacing: 16) {
                        Image(systemName: Tool.notes.symbol)
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.panel.primaryText.opacity(0.6))
                            .frame(width: 26)
                            .accessibilityHidden(true)
                        SettingsLabel(title: Tool.notes.title)
                    }
                }
                .tint(Theme.settingsTint.more)
                .padding(.trailing, 2)
                .modifier(SettingsRowFrame(hasIcon: true))
                .accessibilityIdentifier("settings.Notes")
            }
        }
    }
}

struct RestrictionsPage: View {
    @AppStorage(SettingsKeys.restrictDeleting) private var deleting = false
    @AppStorage(SettingsKeys.restrictMetadata) private var metadata = false

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Prevent", footer: "Useful when lending the iPad to a page-turner or student.") {
                SettingsToggleRow(title: "Deleting scores", isOn: $deleting)
                SettingsToggleRow(title: "Editing metadata", isOn: $metadata)
            }
        }
    }
}

struct PopUpMenusPage: View {
    @AppStorage(SettingsKeys.popUpMenus) private var enabled = true
    @AppStorage(PinnedTools.key) private var pinned = ""

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Pop-up menus", isOn: $enabled)
            }
            .padding(.top, 8)
            if enabled {
                let tools = PinnedTools.parse(pinned)
                SettingsGroup(header: "Pinned Tools") {
                    if !tools.isEmpty {
                        SettingsOrderList(items: tools) { updated in
                            guard tools == PinnedTools.parse(pinned) else { return }
                            pinned = PinnedTools.encode(updated)
                        } row: { tool in
                            SettingsLabel(title: tool.title, symbol: tool.symbol)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .modifier(SettingsRowFrame(hasIcon: true))
                        }
                    }
                }
                if tools.isEmpty {
                    Text("No Tools")
                        .font(.footnote)
                        .foregroundStyle(Theme.panel.secondaryText)
                        .padding(.leading, 20)
                        .padding(.top, -16)
                }
            }
        }
    }
}
