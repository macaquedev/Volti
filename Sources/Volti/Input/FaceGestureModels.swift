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
        case .mouth: "Mouth movement"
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

    /// How strongly one side of the face is gesturing, independent of the other side.
    func signal(for mode: FaceGestureMode, side: FaceSide, baseline: Double) -> Double {
        switch (mode, side) {
        case (.headTurn, .left): max(0, baseline - yawDegrees)
        case (.headTurn, .right): max(0, yawDegrees - baseline)
        case (.wink, .left): blinkLeft
        case (.wink, .right): blinkRight
        case (.mouth, .left): mouthLeft
        case (.mouth, .right): mouthRight
        }
    }
}

enum FaceSide: Sendable {
    case left, right

    var opposite: FaceSide { self == .left ? .right : .left }
}

struct FaceGestureSettings: Codable, Equatable, Sendable {
    var isEnabled = false
    var mode: FaceGestureMode = .headTurn
    var sensitivities: [FaceGestureMode: Double] = [:]
    var leftSensitivities: [FaceGestureMode: Double] = [:]
    var rightSensitivities: [FaceGestureMode: Double] = [:]
    var baselines: [FaceGestureMode: Double] = [:]
    var swapDirections = false
    var backwardNavigation = true

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        mode = try container.decodeIfPresent(FaceGestureMode.self, forKey: .mode) ?? .headTurn
        sensitivities = try container.decodeIfPresent([FaceGestureMode: Double].self, forKey: .sensitivities) ?? [:]
        leftSensitivities = try container.decodeIfPresent([FaceGestureMode: Double].self, forKey: .leftSensitivities) ?? [:]
        rightSensitivities = try container.decodeIfPresent([FaceGestureMode: Double].self, forKey: .rightSensitivities) ?? [:]
        baselines = try container.decodeIfPresent([FaceGestureMode: Double].self, forKey: .baselines) ?? [:]
        swapDirections = try container.decodeIfPresent(Bool.self, forKey: .swapDirections) ?? false
        backwardNavigation = try container.decodeIfPresent(Bool.self, forKey: .backwardNavigation) ?? true
    }

    func sensitivity(for mode: FaceGestureMode) -> Double { sensitivities[mode] ?? 0.5 }

    func sensitivity(for mode: FaceGestureMode, side: FaceSide) -> Double {
        let perSide = side == .left ? leftSensitivities[mode] : rightSensitivities[mode]
        return perSide ?? sensitivity(for: mode)
    }

    func baseline(for mode: FaceGestureMode) -> Double { baselines[mode] ?? 0 }

    func threshold(for mode: FaceGestureMode) -> Double {
        threshold(for: mode, sensitivity: sensitivity(for: mode))
    }

    func threshold(for mode: FaceGestureMode, side: FaceSide) -> Double {
        threshold(for: mode, sensitivity: sensitivity(for: mode, side: side))
    }

    private func threshold(for mode: FaceGestureMode, sensitivity: Double) -> Double {
        let range = mode.thresholdRange
        return range.least + (range.most - range.least) * sensitivity
    }
}
