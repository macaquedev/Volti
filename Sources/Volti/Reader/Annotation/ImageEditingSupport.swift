import UIKit
import UIKit.UIGestureRecognizerSubclass

/// UIKit can reset translation after crossing the pan recognition threshold.
/// A lasso starts at touch-down, including the distance before recognition.
final class AnnotationPan: UIPanGestureRecognizer {
    private(set) var origin: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if origin == nil { origin = touches.first?.location(in: view) }
        super.touchesBegan(touches, with: event)
    }

    override func reset() {
        origin = nil
        super.reset()
    }
}

/// Follows a single touch alongside other recognizers without claiming it, so PencilKit still
/// receives the same stroke.
@MainActor
final class StrokeTracker: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onBegan: (CGPoint) -> Void = { _ in }
    var onMoved: ([CGPoint]) -> Void = { _ in }
    /// The speed-sensitive brush needs the original timestamp of each sample.
    var onSamples: (([UITouch]) -> Void)?
    var onEnded: () -> Void = {}
    var onCancelled: () -> Void = {}
    private var tracked: UITouch?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let active = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
        guard tracked == nil, touches.count == 1, active == 1, let touch = touches.first else {
            stopTracking()
            return
        }
        tracked = touch
        state = .began
        onBegan(touch.location(in: view))
        onSamples?([touch])
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        let samples = event.coalescedTouches(for: tracked) ?? [tracked]
        state = .changed
        if let onSamples { onSamples(samples) }
        else { onMoved(samples.map { $0.location(in: view) }) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        onSamples?([tracked])
        state = .ended
        onEnded()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        stopTracking()
    }

    override func reset() {
        super.reset()
        tracked = nil
    }

    private func stopTracking() {
        if tracked == nil {
            if state == .possible { state = .failed }
        } else {
            state = .cancelled
            onCancelled()
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}

/// Alpha mask for a raster layer's live preview: opaque except where pixels are being erased or lifted.
final class ImageMaskLayer: CALayer {
    var cutout: CGPath?
    var stroke: CGPath?
    var lineWidth: CGFloat = 0

    override init() {
        super.init()
        isOpaque = false
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(in context: CGContext) {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.setBlendMode(.clear)
        if let cutout {
            context.addPath(cutout)
            context.fillPath()
        }
        if let stroke {
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(lineWidth)
            context.addPath(stroke)
            context.strokePath()
        }
    }
}
