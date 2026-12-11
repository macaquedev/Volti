import Foundation

enum TurnDirection: Sendable {
    case next, previous

    var flipped: TurnDirection { self == .next ? .previous : .next }
}

enum FaceGestureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case headTurn, wink, mouth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .headTurn: "Head turn"
        case .wink: "Wink"
        case .mouth: "Mouth left / right"
        }
    }

    /// Signal change from neutral that triggers at minimum and maximum sensitivity.
    var thresholdRange: (least: Double, most: Double) {
        switch self {
        case .headTurn: (28, 6)
        case .wink: (0.8, 0.3)
        case .mouth: (0.6, 0.15)
        }
    }
}

struct FaceSample: Sendable {
    var yawDegrees: Double
    var blinkLeft: Double
    var blinkRight: Double
    var mouthLeft: Double
    var mouthRight: Double

    /// Positive values mean the subject's right.
    func signal(for mode: FaceGestureMode) -> Double {
        switch mode {
        case .headTurn:
            return yawDegrees
        case .wink:
            guard min(blinkLeft, blinkRight) < 0.45 else { return 0 }
            return blinkRight - blinkLeft
        case .mouth:
            return mouthRight - mouthLeft
        }
    }
}

struct FaceGestureSettings: Codable, Equatable, Sendable {
    var isEnabled = false
    var mode: FaceGestureMode = .headTurn
    var sensitivities: [FaceGestureMode: Double] = [:]
    var baselines: [FaceGestureMode: Double] = [:]
    var swapDirections = false

    func sensitivity(for mode: FaceGestureMode) -> Double { sensitivities[mode] ?? 0.5 }

    func baseline(for mode: FaceGestureMode) -> Double { baselines[mode] ?? 0 }

    func threshold(for mode: FaceGestureMode) -> Double {
        let range = mode.thresholdRange
        return range.least + (range.most - range.least) * sensitivity(for: mode)
    }
}
