import SwiftUI

struct AnnotationToolsPage: View {
    private let presets: [AnnotationPreset]
    @State private var options: AnnotationToolSettings
    @AppStorage(AnnotationToolSettings.doubleSpaceKey) private var doubleSpace = false
    private let tint = Theme.settingsTint.annotation

    init() {
        let presets = PresetLibrary.load()
        self.presets = presets
        _options = State(initialValue: AnnotationToolSettings(presets: presets.map { ($0.id, $0.kind.rawValue) }))
    }

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Remember Tool Selection", tint: tint) {
                ForEach(AnnotationToolSettings.Family.allCases, id: \.self) { family in
                    SettingsCheckRow(title: family.title, isOn: Binding(
                        get: { !options.ignored.contains(family) },
                        set: { enabled in
                            if enabled { options.ignored.remove(family) } else { options.ignored.insert(family) }
                            options.save()
                        }))
                    .accessibilityIdentifier("settings.annotation.remember.\(family.rawValue)")
                }
            }
            .disabled(options.defaultID != nil)
            .opacity(options.defaultID == nil ? 1 : 0.35)

            SettingsGroup(header: "Default Tool", tint: tint) {
                SettingsCheckRow(title: "None", isOn: selection(nil))
                ForEach(Array(presets.enumerated()), id: \.element.id) { index, preset in
                    SettingsCheckRow(isOn: selection(preset.id)) {
                        PresetGlyph(preset: preset, settingsTint: tint)
                            .frame(width: 26, height: 30)
                            .accessibilityLabel("\(preset.kind.title) \(index + 1)")
                    }
                    .accessibilityIdentifier("settings.annotation.default.\(preset.id)")
                }
            }

            SettingsGroup(header: "Text", tint: tint) {
                SettingsToggleRow(title: "Add period with double-space", isOn: $doubleSpace)
            }
        }
    }

    private func selection(_ id: UUID?) -> Binding<Bool> {
        Binding(get: { options.defaultID == id }, set: { selected in
            guard selected else { return }
            options.defaultID = id
            options.save()
        })
    }
}
