import SwiftUI

enum SettingsKeys {
    static let splitView = "setting.splitView"
    static let gestureSwipe = "setting.gesture.swipe"
    static let gestureTap = "setting.gesture.tap"
    static let gestureDoubleTap = "setting.gesture.doubleTap"
    static let gestureUndo = "setting.gesture.undo"
    static let gestureRedo = "setting.gesture.redo"
    static let gestureShowSidebar = "setting.gesture.showSidebar"
    static let gestureTopCorners = "setting.gesture.topCorners"
    static let externalAudio = "setting.useExternalAudio"
    static let pdfAnnotations = "setting.pdfAnnotations"
    static let exitTwoUp = "setting.exitTwoUpToAnnotate"
    static let variableWidth = "setting.variableWidth"
    static let flipScope = "setting.flipScope"
    static let pageAdvance = "setting.pageAdvance"
    static let ignoreArticles = "setting.sortIgnoringArticles"
    static let restrictDeleting = "restriction.deleting"
    static let restrictMetadata = "restriction.metadata"
    static let restrictSettings = "restriction.settings"
    static let pencilAutoAnnotate = "setting.pencilAutoEnter"
    static let preventFingerDrawing = "setting.preventFingerDrawing"
    static let rememberTool = "setting.rememberTool"
    static let largeLinks = "setting.largeLinks"
    static let contextualMenus = "setting.contextualMenus"
    static let renamePDFs = "setting.renamePDFWithTitle"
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

enum PageAdvance: String, CaseIterable {
    case visiblePages, singlePage

    var title: String { self == .visiblePages ? "Visible pages" : "Single page" }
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

struct SearchSettingsPage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(SearchCategory.orderKey) private var order = ""
    @State private var revision = 0

    private func move(_ category: SearchCategory, by offset: Int) {
        var categories = SearchCategory.ordered(order)
        guard let index = categories.firstIndex(of: category), categories.indices.contains(index + offset) else { return }
        categories.swapAt(index, index + offset)
        order = categories.map(\.rawValue).joined(separator: ",")
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "Recently Played") {
                SettingsPickerRow(
                    title: "Show recent items", options: [0, 3, 5, 10, 20].map { ($0, $0 == 0 ? "Off" : "\($0)") },
                    selection: $settings.showRecentItems)
            }
            SettingsGroup(header: "Search Results", footer: "Choose which kinds of results the Search panel shows.") {
                let categories = SearchCategory.ordered(order)
                ForEach(categories) { category in
                    HStack(spacing: 0) {
                        Button("Move \(category.title) up", systemImage: "chevron.up") { move(category, by: -1) }
                            .labelStyle(.iconOnly)
                            .disabled(category == categories.first)
                            .frame(width: 44, height: 44)
                        Button("Move \(category.title) down", systemImage: "chevron.down") { move(category, by: 1) }
                            .labelStyle(.iconOnly)
                            .disabled(category == categories.last)
                            .frame(width: 44, height: 44)
                        SettingsToggleRow(title: category.title, isOn: Binding(
                            get: { _ = revision; return category.isIncluded },
                            set: { UserDefaults.standard.set($0, forKey: category.storageKey); revision += 1 }))
                    }

                }
            }
        }
    }
}

struct MIDISettingsPage: View {
    var body: some View {
        SettingsScroll {
            SettingsGroup(footer: "Volti does not send or receive MIDI yet. Program and channel numbers you set in a score's Metadata panel are saved for when it does.") {
                SettingsTextRow(text: "MIDI devices and commands")
            }
        }
    }
}

struct AboutPage: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Settings") {
                SettingsLinkRow(title: "Face gestures", route: SettingsRoute.faceGestures)
            }
            SettingsGroup(footer: "Volti is free and open source. Every feature is included; there is no subscription. Music symbols use the Bravura and Leland fonts, licensed under the SIL Open Font License 1.1.") {
                SettingsButtonRow(title: "Version", value: version) {}
                SettingsButtonRow(title: "Licence", value: "Open source") {}
            }
        }
    }
}

enum DoubleTapAction: String, CaseIterable {
    case showViewOptions, off

    var title: String { self == .showViewOptions ? "Show view options" : "Off" }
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
        SettingsScroll {
            SettingsGroup(header: "Navigation", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Swipe", symbol: "arrow.right", isOn: $swipe)
                SettingsToggleRow(title: "Tap", symbol: "circle.fill", isOn: $tap)
            }
            SettingsGroup(header: "General", tint: Theme.settingsTint.navigation) {
                SettingsPickerRow(
                    title: "Double tap", symbol: "circle.fill",
                    options: DoubleTapAction.allCases.map { ($0, $0.title) }, selection: $doubleTap)
                SettingsButtonRow(title: "Two finger single tap", symbol: "circle.grid.2x1.fill", value: "Off", showsChevron: true) {}
                SettingsButtonRow(title: "Three finger single tap", symbol: "ellipsis", value: "Off", showsChevron: true) {}
                SettingsButtonRow(title: "Tap and hold", symbol: "smallcircle.filled.circle", value: "Annotate", showsChevron: true) {}
                SettingsButtonRow(title: "Tap and hold with two fingers", symbol: "circle.grid.2x1", value: "Off", showsChevron: true) {}
                SettingsButtonRow(title: "Tap and hold with three fingers", symbol: "ellipsis.circle", value: "Off", showsChevron: true) {}
            }
            SettingsGroup(header: "Annotation mode", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Undo", symbol: "circle.grid.2x1.fill", isOn: $undo)
                SettingsToggleRow(title: "Redo", symbol: "ellipsis", isOn: $redo)
            }
            SettingsGroup(header: "Split View", tint: Theme.settingsTint.navigation) {
                SettingsToggleRow(title: "Show sidebar", symbol: "sidebar.left", isOn: $showSidebar)
            }
            SettingsGroup(
                header: "Shortcuts",
                footer: "Tap the top left or right corner of the page to access the last-used item on that side of the toolbar",
                tint: Theme.settingsTint.navigation
            ) {
                SettingsToggleRow(title: "Top corners", symbol: "circle.fill", isOn: $topCorners)
            }
        }
    }
}

struct ControlsPage: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Keep seek bar visible", isOn: $settings.keepSeekBarVisible)
            }
        }
    }
}

struct MenusPage: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Section headers", isOn: $settings.showSectionHeaders)
                SettingsToggleRow(title: "Index strip", isOn: $settings.showIndexStrip)
            }
        }
    }
}

struct ThemePage: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "Interface") {
                SettingsPickerRow(
                    title: "Interface style", options: InterfaceStyle.allCases.map { ($0, $0.title) }, selection: $settings.interfaceStyle)
            }
            SettingsGroup(header: "Dark Mode") {
                SettingsToggleRow(title: "Page dimming", isOn: $settings.pageDimming)
            }
        }
    }
}

struct SortingPage: View {
    @AppStorage(SettingsKeys.ignoreArticles) private var ignoreArticles = true

    var body: some View {
        SettingsScroll {
            SettingsGroup(footer: "Sorts \u{201C}The Messiah\u{201D} under M. Takes effect the next time the library reloads.") {
                SettingsToggleRow(title: "Ignore The, A and An", isOn: $ignoreArticles)
            }
        }
    }
}

struct PDFAnnotationsPage: View {
    @AppStorage(SettingsKeys.pdfAnnotations) private var pdfAnnotations = true

    var body: some View {
        SettingsScroll {
            SettingsGroup(footer: "Show comments and drawings saved inside PDFs by other apps.") {
                SettingsToggleRow(title: "PDF annotations", isOn: $pdfAnnotations)
            }
        }
    }
}

struct PencilPage: View {
    @AppStorage(SettingsKeys.pencilAutoAnnotate) private var autoAnnotate = true
    @AppStorage(SettingsKeys.preventFingerDrawing) private var preventFingerDrawing = false

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Start annotating with Pencil", isOn: $autoAnnotate)
                SettingsToggleRow(title: "Only draw with Pencil", isOn: $preventFingerDrawing)
            }
        }
    }
}

struct AnnotationToolsPage: View {
    @AppStorage(SettingsKeys.rememberTool) private var rememberTool = true

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Remember last tool", isOn: $rememberTool)
            }
        }
    }
}

struct AccessibilityPage: View {
    @AppStorage(SettingsKeys.largeLinks) private var largeLinks = false
    @AppStorage(SettingsKeys.contextualMenus) private var contextualMenus = true

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Larger links and buttons", isOn: $largeLinks)
                SettingsToggleRow(title: "Contextual menus", isOn: $contextualMenus)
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
    @AppStorage(SettingsKeys.renamePDFs) private var renamePDFs = false
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsToggleRow(title: "Rename PDFs to match titles", isOn: $renamePDFs)
            }
            SettingsGroup(footer: "Looks for PDFs added to the Volti folder in the Files app.") {
                SettingsButtonRow(title: "Rescan library") { Task { await app.rescan() } }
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

struct HelpPage: View {
    private let topics = [
        ("Open a score", "Tap the note button at the top left, then choose a score."),
        ("Turn pages", "Tap the right or left side of the page, swipe, or use a Bluetooth page turner."),
        ("Bookmarks and setlists", "Use the book and list buttons next to the note button."),
        ("Face gestures", "Turn them on from Display Options, then adjust them in Settings ▸ Face Gestures."),
        ("Backups", "Tools ▸ Backup keeps daily backups and recently deleted scores."),
    ]

    var body: some View {
        SettingsScroll {
            ForEach(topics, id: \.0) { topic in
                SettingsGroup(header: topic.0) { SettingsTextRow(text: topic.1) }
            }
        }
    }
}
