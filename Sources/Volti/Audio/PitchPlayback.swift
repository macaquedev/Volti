import Foundation

extension PitchButtonValue.Style: Identifiable {
    static let pipeSounds: [Self] = [.clarinet, .piano, .tone]
    var id: String { rawValue }

    var title: String {
        self == .continuousTone ? "Tone (continuous)" : rawValue.capitalized
    }

    /// Relative harmonic strengths for the local synthesizer.
    var harmonics: [Double] {
        switch self {
        case .default, .clarinet: [1, 0, 0.5, 0, 0.3, 0, 0.15]
        case .piano: [1, 0.5, 0.3, 0.2, 0.1, 0.05]
        case .strings: [1, 0.56, 0.38, 0.29, 0.18, 0.14, 0.12, 0.08]
        case .horns: [1, 0.84, 0.47, 0.18, 0.06]
        case .tone, .continuousTone: [1]
        }
    }

    var sustained: Bool {
        switch self {
        case .default, .clarinet, .piano, .tone: false
        case .strings, .horns, .continuousTone: true
        }
    }
}

/// Resolve a button for one performance without altering the score's pitch pipe.
struct PitchPlayback: Equatable {
    static let duration: TimeInterval = 3
    static let referenceRange = 400.0...500.0

    let midiNote: Int
    let style: PitchButtonValue.Style
    let repeats: Bool
    var endsAutomatically: Bool { !repeats && !style.sustained }

    init(pipe: PitchPipeSetting, sound: PitchButtonValue.Style, repeats: Bool, button: PitchButtonValue?) {
        let override = button?.style ?? .default
        style = override == .default ? sound : override
        if let button, let note = button.pitchClass,
           let selected = PitchPipeSetting(noteIndex: note, octaveShift: button.octaveShift, isF: false) {
            midiNote = selected.midiNote
        } else {
            midiNote = pipe.midiNote
        }
        self.repeats = repeats && override == .default
    }
}
