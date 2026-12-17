import SwiftUI

struct MetronomeSettingsPage: View {
    @AppStorage(MetronomePreferences.tick) private var tick = ""
    @AppStorage(MetronomePreferences.tock) private var tock = ""
    @AppStorage(MetronomePreferences.tint) private var tint = RGBA.black.hex
    @AppStorage(MetronomePreferences.size) private var size = 0
    @State private var sounds: [(value: String, label: String)] = [("", "Default")]

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Audible", footer: "Choose a .wav file from your Volti library to customise the metronome's sounds.") {
                soundPicker("Metronome 'tick' sound", selection: $tick)
                soundPicker("Metronome 'tock' sound", selection: $tock)
            }
            SettingsGroup(header: "Visible") {
                ColorPicker(selection: Binding(
                    get: { RGBA(hex: tint).color },
                    set: { tint = RGBA(UIColor($0)).hex }
                ), supportsOpacity: true) {
                    SettingsLabel(title: "Tint colour")
                }
                .modifier(SettingsRowFrame(hasIcon: false))
                .accessibilityIdentifier("settings.metronome.tint")
                SettingsPickerRow(title: "Size", options: [(0, "Regular"), (1, "Large"), (2, "Extra large")],
                                  selection: $size)
            }
        }
        .task {
            let choices = await Task.detached {
                MetronomeSounds.library().map { file in
                    (value: file.key, label: file.key.hasPrefix("audio/")
                        ? ScoreTrack.file(file.value.lastPathComponent).displayName : file.value.lastPathComponent)
                }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            }.value
            sounds = [("", "Default")] + choices
        }
    }

    private func soundPicker(_ title: String, selection: Binding<String>) -> some View {
        SettingsPickerRow(title: title, options: sounds, selection: Binding(
            get: { sounds.contains { $0.value == selection.wrappedValue } ? selection.wrappedValue : "" },
            set: { selection.wrappedValue = $0 }
        ))
    }
}
