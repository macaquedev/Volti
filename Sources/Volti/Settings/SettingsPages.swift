import SwiftUI

enum SettingsKeys {
    static let splitView = "setting.splitView"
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
    @State private var revision = 0

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "Recently Played") {
                SettingsPickerRow(
                    title: "Show recent items", options: [0, 3, 5, 10, 20].map { ($0, $0 == 0 ? "Off" : "\($0)") },
                    selection: $settings.showRecentItems)
            }
            SettingsGroup(header: "Search Results", footer: "Choose which kinds of results the Search panel shows.") {
                ForEach(SearchCategory.allCases) { category in
                    SettingsToggleRow(title: category.title, isOn: Binding(
                        get: { _ = revision; return category.isIncluded },
                        set: { UserDefaults.standard.set($0, forKey: category.storageKey); revision += 1 }))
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
            SettingsGroup(footer: "Volti is free and open source. Every feature is included; there is no subscription. Music symbols use the Bravura and Leland fonts, licensed under the SIL Open Font License 1.1.") {
                SettingsButtonRow(title: "Version", value: version) {}
                SettingsButtonRow(title: "Licence", value: "Open source") {}
            }
        }
    }
}

struct GesturesPage: View {
    private let gestures = [
        ("Tap left or right edge", "Previous or next page"),
        ("Tap centre", "Show or hide controls"),
        ("Double-tap centre", "Display Options"),
        ("Swipe left or right", "Turn the page"),
        ("Long press", "Annotate"),
    ]

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                SettingsLinkRow(title: "Face Gestures", symbol: "face.smiling", route: SettingsRoute.faceGestures)
            }
            SettingsGroup(header: "Touch", footer: "Touch gestures can't be remapped yet.") {
                ForEach(gestures, id: \.0) { gesture in
                    SettingsButtonRow(title: gesture.0, value: gesture.1) {}
                }
            }
        }
    }
}

struct ShortcutsPage: View {
    private let shortcuts = [
        ("Right arrow, Space, Page Down", "Next page"),
        ("Left arrow, Page Up", "Previous page"),
        ("Return", "Next page"),
    ]

    var body: some View {
        SettingsScroll {
            SettingsGroup(footer: "Bluetooth page turners that act as keyboards work automatically.") {
                ForEach(shortcuts, id: \.0) { shortcut in
                    SettingsButtonRow(title: shortcut.1, value: shortcut.0) {}
                }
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
            SettingsGroup {
                SettingsPickerRow(
                    title: "Interface", options: InterfaceStyle.allCases.map { ($0, $0.title) }, selection: $settings.interfaceStyle)
                SettingsToggleRow(title: "Dim pages in dark mode", isOn: $settings.pageDimming)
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
