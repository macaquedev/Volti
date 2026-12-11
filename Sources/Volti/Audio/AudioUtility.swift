import Foundation

enum AudioUtility: String, CaseIterable, Identifiable {
    case metronome, pitch, tuner

    static let storageKey = "audio.lastUtility"

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .metronome: "metronome"
        case .pitch: "tuningfork"
        case .tuner: "safari"
        }
    }
}
