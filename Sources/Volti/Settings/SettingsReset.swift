import Foundation

enum SettingsReset {
    static let drawingPresetsKey = "annotation.presets"

    /// PresetLibrary seeds the default tools and migration flags on its next load.
    /// Keep remembered tool preferences, custom stamp artwork and saved marks intact.
    static func drawingPresets(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: drawingPresetsKey)
    }
}
