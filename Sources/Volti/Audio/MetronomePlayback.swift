import Foundation

enum MetronomeMode: String, CaseIterable, Identifiable {
    case off, audible, visible, both

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var isAudible: Bool { self == .audible || self == .both }
    var isVisible: Bool { self == .visible || self == .both }
}

/// A tempo button affects the click and the visual beat. The tempo on
/// the score and in the panel stays available for Revert.
struct MetronomePlayback {
    static let tempoRange = 20.0...300.0
    private(set) var lastMode = MetronomeMode.both
    private(set) var tempoOverride: Double?

    mutating func select(_ mode: MetronomeMode) {
        if mode == .off { tempoOverride = nil }
        else { lastMode = mode }
    }

    mutating func setTempo(_ value: String) {
        if value.isEmpty { tempoOverride = nil }
        else if let tempo = Double(value), tempo.isFinite { tempoOverride = Self.bounded(tempo) }
    }

    static func bounded(_ tempo: Double) -> Double {
        min(tempoRange.upperBound, max(tempoRange.lowerBound, tempo))
    }

    mutating func start(tempo: Int) -> MetronomeMode {
        if tempo > 0 { tempoOverride = Self.bounded(Double(tempo)) }
        return lastMode
    }
}
