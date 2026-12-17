import SwiftUI

struct PencilPage: View {
    private typealias Preferences = PencilPreferences
    @AppStorage(SettingsKeys.pencilAutoAnnotate) private var autoEnter = true
    @AppStorage(SettingsKeys.preventFingerDrawing) private var preventFingerDrawing = false
    @AppStorage(Preferences.exit.key) private var exit = Preferences.exit.fallback
    @AppStorage(Preferences.tilt) private var tilt = true
    @AppStorage(Preferences.pressure) private var pressure = true
    @AppStorage(Preferences.anyTime) private var anyTime = false
    @AppStorage(Preferences.hover) private var hover = true
    @AppStorage(Preferences.tap.key) private var tap = Preferences.tap.fallback
    @AppStorage(Preferences.pinch) private var pinch = true
    @AppStorage(Preferences.swipe.key) private var swipe = Preferences.swipe.fallback
    @State private var choosingExit = false

    private let tint = Theme.settingsTint.annotation
    private let exitTitle = "Automatically exit annotation mode"

    var body: some View {
        SettingsScroll {
            SettingsGroup(tint: tint) {
                SettingsToggleRow(title: "Automatically enter annotation mode", isOn: $autoEnter)
                SettingsButtonRow(title: exitTitle, value: exit.rawValue) { choosingExit = true }
                    .padding(.leading, 11)
                    .disabled(!autoEnter).opacity(autoEnter ? 1 : 0.35)
            }
            SettingsGroup(header: "Drawing", tint: tint) {
                SettingsToggleRow(title: "Prevent finger drawing", isOn: $preventFingerDrawing)
            }
            SettingsGroup(header: "Variable width", tint: tint) {
                SettingsToggleRow(title: "Tilt", isOn: $tilt)
                SettingsToggleRow(title: "Pressure", isOn: $pressure)
            }
            SettingsGroup(header: "System Gestures", tint: tint) {
                SettingsPickerRow(title: "Switch tools", options: [(false, "Annotation mode"), (true, "Any time")],
                                  selection: $anyTime)
            }
            SettingsGroup(header: "Hover", footer: "Apple Pencil hover support is available on select iPad models.", tint: tint) {
                SettingsToggleRow(title: "Hover indicator", isOn: $hover)
                SettingsPickerRow(title: "Tap", options: Preferences.Tap.allCases.map { ($0, $0.rawValue) }, selection: $tap)
                    .disabled(!hover).opacity(hover ? 1 : 0.35)
                SettingsPickerRow(title: "Pinch", options: [(true, "Resize"), (false, "Off")], selection: $pinch)
                    .disabled(!hover).opacity(hover ? 1 : 0.35)
                SettingsPickerRow(title: "Swipe", options: Preferences.Swipe.allCases.map { ($0, $0.rawValue) }, selection: $swipe)
                    .disabled(!hover).opacity(hover ? 1 : 0.35)
            }
        }
        .alert(exitTitle, isPresented: $choosingExit) {
            ForEach(Preferences.Exit.allCases, id: \.self) { option in
                Button(option.rawValue + (exit == option ? " ✓" : "")) { exit = option }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Choose to automatically exit annotation mode after a very short delay, a longer delay, or choose to leave annotation mode on until you explicitly save or discard your changes.")
        }
    }
}
