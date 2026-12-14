#if VOLTI_REMOTE
import QuartzCore
import UIKit

/// Logs how long each stage of a page turn blocks the main thread, then watches the
/// display link through the animation and logs the frames it missed.
@MainActor
final class TurnProfiler: NSObject {
    static let shared = TurnProfiler()

    private var label = ""
    private var started: CFTimeInterval = 0
    private var lapStart: CFTimeInterval = 0
    private var laps: [String] = []
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var worstGap: CFTimeInterval = 0
    private var missed = 0
    private var frames = 0
    private var watchUntil: CFTimeInterval = 0

    func begin(_ label: String) {
        finish()
        self.label = label
        started = CACurrentMediaTime()
        lapStart = started
        laps = []
    }

    func lap(_ stage: String) {
        guard started > 0 else { return }
        let now = CACurrentMediaTime()
        laps.append("\(stage) \(Self.ms(now - lapStart))")
        lapStart = now
    }

    func watchAnimation(for duration: TimeInterval) {
        guard started > 0 else { return }
        lap("transition setup")
        lastFrame = 0
        worstGap = 0
        missed = 0
        frames = 0
        watchUntil = CACurrentMediaTime() + duration + 0.15
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let expected = link.targetTimestamp - link.timestamp
        if lastFrame > 0 {
            let gap = link.timestamp - lastFrame
            worstGap = max(worstGap, gap)
            if expected > 0, gap > expected * 1.5 { missed += Int((gap / expected).rounded()) - 1 }
        } else {
            laps.append("first frame +\(Self.ms(link.timestamp - started))")
        }
        lastFrame = link.timestamp
        frames += 1
        if link.timestamp >= watchUntil { finish() }
    }

    private func finish() {
        guard started > 0 else { return }
        link?.invalidate()
        link = nil
        DebugLog.write("turn \(label): \(laps.joined(separator: ", ")); frames \(frames), missed \(missed), worst gap \(Self.ms(worstGap))")
        started = 0
    }

    private static func ms(_ seconds: CFTimeInterval) -> String {
        String(format: "%.1f ms", seconds * 1000)
    }
}
#endif
