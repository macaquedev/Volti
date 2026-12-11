import SwiftUI

struct SettingsRoot: View {
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        List {
            Section("General") {
                Toggle("Auto-lock (keep screen awake)", isOn: $settings.keepAwake)
                link("Search", "magnifyingglass") { SearchGeneralSettings() }
                link("MIDI", "pianokeys") { MIDISettings() }
                link("Extras", "sparkles") { ExtrasSettings() }
            }
            Section("Navigation") {
                Toggle("Up next", isOn: $settings.upNext)
                link("Gestures", "hand.tap") { GesturesSettings() }
                link("Page turners & shortcuts", "keyboard") { ShortcutsSettings() }
                link("Page transitions", "rectangle.2.swap") { TransitionSettings() }
                Toggle("Flip between scores", isOn: $settings.flipBetweenScores)
                link("Page advance", "arrow.right.to.line") { PageAdvanceSettings() }
            }
            Section("Appearance") {
                Toggle("Show status bar", isOn: $settings.showStatusBar)
                PlaceholderToggleRow(title: "Split view", key: "splitView")
                link("Controls", "slider.horizontal.below.rectangle") { ControlsSettings() }
                link("Menus", "list.bullet.rectangle") { MenusSettings() }
                link("Theme", "paintpalette") { ThemeSettings() }
            }
            Section("Metadata") {
                PlaceholderToggleRow(title: "Use external audio", key: "useExternalAudio")
                link("Sorting", "arrow.up.arrow.down") { SortingSettings() }
                link("PDF annotations", "doc.text.magnifyingglass") { PDFAnnotationSettings() }
            }
            Section("Annotation") {
                PlaceholderToggleRow(title: "Exit two-up mode to annotate", key: "exitTwoUpToAnnotate")
                link("Apple Pencil", "applepencil") { PencilSettings() }
                link("Annotation tools", "pencil.tip") { AnnotationToolsSettings() }
                PlaceholderToggleRow(title: "Variable width", key: "variableWidth")
            }
            Section("More") {
                link("Accessibility", "accessibility") { AccessibilitySettings() }
                link("App icon", "app") { PlaceholderSettings(title: "App Icon", note: "Alternate app icons arrive later.") }
                link("Advanced options", "gearshape.2") { AdvancedSettings() }
                link("Restrictions", "lock") { PlaceholderSettings(title: "Restrictions", note: "Passcode and feature restrictions arrive later.") }
                link("Reset", "arrow.counterclockwise") { ResetSettings() }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
    }

    private func link<Destination: View>(_ title: String, _ symbol: String, @ViewBuilder _ destination: () -> Destination) -> some View {
        NavigationLink { destination() } label: { Label(title, systemImage: symbol) }
    }
}
