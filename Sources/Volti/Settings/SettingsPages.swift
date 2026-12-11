import SwiftUI

struct SearchGeneralSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Recent Items") {
                Stepper("Show recent items: \(settings.showRecentItems)", value: $settings.showRecentItems, in: 0...20)
            }
            Section("Search Results") {
                NavigationLink("Search results") {
                    PlaceholderList(title: "Search Results", rows: ["Items", "Text", "Composers", "Genres", "Tags", "Labels", "Setlists", "Actions", "Bookmarks"])
                }
            }
            Section("Bookmarks") {
                PlaceholderToggleRow(title: "Suggest page numbers", key: "suggestPageNumbers")
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MIDISettings: View {
    var body: some View {
        PlaceholderList(
            title: "MIDI",
            rows: ["Send commands", "Receive shortcuts", "Synthesizer", "MIDI network setup", "Bluetooth MIDI devices"])
    }
}

struct ExtrasSettings: View {
    var body: some View {
        List {
            NavigationLink("Pop-up menus") {
                PlaceholderSettings(title: "Pop-up Menus", note: "Long-press shortcuts on toolbar buttons are fixed for now.")
            }
            NavigationLink("Face gestures") { FaceGestureSettingsView() }
        }
        .navigationTitle("Extras")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GesturesSettings: View {
    var body: some View {
        PlaceholderList(
            title: "Gestures",
            rows: ["Tap left / right: turn page", "Tap centre: show or hide controls", "Double-tap centre: Display Options", "Swipe: turn page", "Tap and hold: annotate"],
            note: "Remapping gestures arrives in a later phase.")
    }
}

struct ShortcutsSettings: View {
    var body: some View {
        PlaceholderList(
            title: "Page Turners & Shortcuts",
            rows: ["Next page", "Previous page", "Next score", "Previous score", "Show or hide controls"],
            note: "Arrow keys, space, return and page up/down turn pages. Custom pedal mapping arrives later.")
    }
}

struct TransitionSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        List {
            Picker("Page transitions", selection: $settings.pageTransition) {
                ForEach(PageTransition.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .navigationTitle("Page Transitions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PageAdvanceSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        List {
            Picker("Page advance", selection: $settings.halfPageTurns) {
                Text("Full page").tag(false)
                Text("Half page").tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .navigationTitle("Page Advance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ControlsSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Toggle("Keep seek bar when title bar hides", isOn: $settings.keepSeekBarVisible)
        }
        .navigationTitle("Controls")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MenusSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            Toggle("Show section headers", isOn: $settings.showSectionHeaders)
            Toggle("Show index strip", isOn: $settings.showIndexStrip)
        }
        .navigationTitle("Menus")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ThemeSettings: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Form {
            NavigationLink("Colors") { PlaceholderSettings(title: "Colors", note: "Custom colour themes arrive later.") }
            Picker("Interface style", selection: $settings.interfaceStyle) {
                ForEach(InterfaceStyle.allCases) { Text($0.title).tag($0) }
            }
            NavigationLink("Icon weight") { PlaceholderSettings(title: "Icon Weight", note: "Icon weight options arrive later.") }
            PlaceholderToggleRow(title: "Background color", key: "backgroundColor", defaultValue: true)
            Toggle("Page dimming", isOn: $settings.pageDimming)
        }
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SortingSettings: View {
    var body: some View {
        Form {
            PlaceholderToggleRow(title: "Show bookmarks in library", key: "showBookmarksInLibrary", defaultValue: true)
            PlaceholderToggleRow(title: "Smart sorting", key: "smartSorting", defaultValue: true)
        }
        .navigationTitle("Sorting")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PDFAnnotationSettings: View {
    var body: some View {
        PlaceholderSettings(title: "PDF Annotations", note: "Reading annotations embedded in PDFs arrives with the annotation phase.")
    }
}

struct PencilSettings: View {
    var body: some View {
        Form {
            PlaceholderToggleRow(title: "Automatically enter annotation mode", key: "pencilAutoEnter")
            NavigationLink("Automatically exit annotation mode") {
                PlaceholderList(title: "Auto Exit", rows: ["Never", "After 5 seconds", "After 10 seconds"])
            }
            PlaceholderToggleRow(title: "Prevent finger drawing", key: "preventFingerDrawing")
            PlaceholderToggleRow(title: "Variable width", key: "pencilVariableWidth")
            PlaceholderToggleRow(title: "Switch tools", key: "pencilSwitchTools")
        }
        .navigationTitle("Apple Pencil")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AnnotationToolsSettings: View {
    var body: some View {
        Form {
            PlaceholderToggleRow(title: "Remember tool selection", key: "rememberTool")
            NavigationLink("Default tool") { PlaceholderList(title: "Default Tool", rows: ["Pen", "Highlighter", "Eraser"]) }
            PlaceholderToggleRow(title: "Add period with double-space", key: "periodDoubleSpace")
        }
        .navigationTitle("Annotation Tools")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AccessibilitySettings: View {
    var body: some View {
        Form {
            PlaceholderToggleRow(title: "Enable reflow", key: "enableReflow")
            NavigationLink("Link & button size") { PlaceholderList(title: "Size", rows: ["Small", "Medium", "Large", "Extra large"]) }
            NavigationLink("Metronome sounds") { PlaceholderSettings(title: "Metronome Sounds", note: "Arrives with the audio phase.") }
            PlaceholderToggleRow(title: "Drag and drop", key: "dragAndDrop", defaultValue: true)
            PlaceholderToggleRow(title: "Contextual menus", key: "contextualMenus", defaultValue: true)
            PlaceholderToggleRow(title: "Full-screen menus", key: "fullScreenMenus")
        }
        .navigationTitle("Accessibility")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AdvancedSettings: View {
    var body: some View {
        Form {
            NavigationLink("CSV export encoding") { PlaceholderList(title: "Encoding", rows: ["UTF-8", "UTF-16"]) }
            PlaceholderToggleRow(title: "Rename PDF with title", key: "renamePDFWithTitle")
        }
        .navigationTitle("Advanced Options")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ResetSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(ViewingSettings.self) private var settings
    @State private var confirmingReset = false

    var body: some View {
        Form {
            Button("Reset default settings", role: .destructive) { confirmingReset = true }
            Button("Reset stamps") {}.disabled(true)
            Button("Reset drawing presets") {}.disabled(true)
            Button("Rescan Documents folder") { Task { await app.rescan() } }
        }
        .navigationTitle("Reset")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Reset all settings to their defaults?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Settings", role: .destructive) { settings.resetToDefaults() }
        }
    }
}
