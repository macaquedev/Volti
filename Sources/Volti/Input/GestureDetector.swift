import Foundation

struct GestureDetector {
    static let cooldown: TimeInterval = 0.8
    static let rearmLevel = 0.35

    var settings = FaceGestureSettings()
    private(set) var level = 0.0
    private var isArmed = true
    private var cooldownUntil: TimeInterval = 0

    mutating func reset() {
        level = 0
        isArmed = true
        cooldownUntil = 0
    }

    mutating func process(_ sample: FaceSample, at time: TimeInterval) -> TurnDirection? {
        let mode = settings.mode
        let deviation = sample.signal(for: mode) - settings.baseline(for: mode)
        level = deviation / settings.threshold(for: mode, side: deviation >= 0 ? .right : .left)

        if abs(level) < Self.rearmLevel { isArmed = true }
        guard isArmed, time >= cooldownUntil, abs(level) >= 1 else { return nil }

        isArmed = false
        cooldownUntil = time + Self.cooldown
        let direction: TurnDirection = level > 0 ? .next : .previous
        return settings.swapDirections ? direction.flipped : direction
    }
}
