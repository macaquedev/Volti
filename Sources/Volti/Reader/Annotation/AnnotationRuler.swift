import UIKit

/// Lives above the scroll view so the guide stays put as the paper moves.
/// Only the band itself takes touches. The editor projects marks onto it.
final class AnnotationRuler: UIView, UIGestureRecognizerDelegate {
    private static let positionKey = "annotation.rulerPosition"
    private let strip = UIView()
    private let badge = UILabel()
    private var viewport = CGRect.zero
    private(set) var pose: RulerGeometry
    private var start: RulerGeometry?
    private var pivot = CGPoint.zero
    private var translation = CGSize.zero
    private var rotation: CGFloat = 0
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(dragRuler(_:)))
    private lazy var turn = UIRotationGestureRecognizer(target: self, action: #selector(rotate(_:)))

    override init(frame: CGRect) {
        pose = RulerGeometry(viewport: frame.size)
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clipsToBounds = true
        isMultipleTouchEnabled = true
        accessibilityIdentifier = "annotation.ruler.band"
        // The shadow also covers the paper behind the translucent band.
        // White at this opacity leaves black ink at 165 and white paper at 241.
        strip.backgroundColor = UIColor(white: 1, alpha: 165 / 255)
        strip.layer.borderColor = UIColor(white: 0, alpha: 0.16).cgColor
        strip.layer.shadowColor = UIColor.black.cgColor
        strip.layer.shadowOpacity = 0.15
        strip.layer.shadowOffset = .zero
        strip.layer.shadowRadius = 2
        addSubview(strip)

        badge.bounds.size = CGSize(width: 56, height: 56)
        badge.textAlignment = .center
        badge.textColor = .white
        badge.font = .systemFont(ofSize: 22, weight: .semibold)
        badge.layer.cornerRadius = 28
        badge.clipsToBounds = true
        badge.isHidden = true
        addSubview(badge)
        pan.maximumNumberOfTouches = 2
        for gesture in [pan, turn] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !bounds.isEmpty, viewport != bounds else { return }
        var saved = RulerGeometry.Position(pose, in: viewport)
        if saved == nil, let data = UserDefaults.standard.data(forKey: Self.positionKey) {
            saved = try? JSONDecoder().decode(RulerGeometry.Position.self, from: data)
        }
        viewport = bounds
        pose = saved?.restored(in: bounds) ?? RulerGeometry(viewport: bounds.size)
        let length = 2 * hypot(bounds.width, bounds.height)
        strip.bounds.size = CGSize(width: length, height: RulerGeometry.thickness)
        strip.layer.borderWidth = 1 / traitCollection.displayScale
        strip.layer.shadowPath = UIBezierPath(rect: strip.bounds).cgPath
        display()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point) && pose.contains(point)
    }

    // Stamp and brush sizes are in page units. The capture band is always
    // measured on screen, including when the page is cropped or zoomed.
    private func radius(for diameter: CGFloat, in editor: UIView) -> CGFloat {
        let a = convert(CGPoint.zero, from: editor)
        let b = convert(CGPoint(x: diameter / 2, y: 0), from: editor)
        return hypot(b.x - a.x, b.y - a.y)
    }

    /// A shape snaps its endpoints independently, even when released just
    /// inside the band. A stamp sits outside it by half the stamp box.
    func aligned(_ point: CGPoint, in editor: UIView, stampDiameter: CGFloat? = nil) -> CGPoint {
        let location = convert(point, from: editor)
        guard let edge = pose.edge(near: location, includingInterior: stampDiameter == nil),
              let p = pose.projected(location, onto: edge, offset: stampDiameter.map { radius(for: $0, in: editor) } ?? 0,
                                     in: convert(editor.bounds, from: editor)) else { return point }
        return convert(p, to: editor)
    }

    func stroke(from point: CGPoint, diameter: CGFloat, in editor: UIView) -> RulerGeometry.Stroke {
        RulerGeometry.Stroke(ruler: pose, start: convert(point, from: editor), offset: radius(for: diameter, in: editor),
                             bounds: convert(editor.bounds, from: editor))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view === self
    }

    private func display() {
        strip.center = pose.center
        strip.transform = CGAffineTransform(rotationAngle: pose.angle)
        let turning = turn.state == .began || turn.state == .changed
        badge.isHidden = !turning
        if turning {
            badge.center = turn.location(in: self)
            badge.text = pose.angleLabel
            badge.backgroundColor = pose.isSnapped ? UIColor(red: 0, green: 103 / 255, blue: 133 / 255, alpha: 1) : .black
        }
    }

    @objc private func dragRuler(_ sender: UIPanGestureRecognizer) {
        if sender.state == .began { sender.setTranslation(.zero, in: self) }
        let t = sender.translation(in: self)
        translation = CGSize(width: t.x, height: t.y)
        update(sender)
    }

    @objc private func rotate(_ sender: UIRotationGestureRecognizer) {
        if sender.state == .began {
            let location = sender.location(in: self)
            pivot = CGPoint(x: location.x - translation.width, y: location.y - translation.height)
        }
        // UIKit already discounts the rotation needed to recognise the gesture.
        // Keep any remaining motion in the first sample.
        rotation = sender.rotation
        update(sender)
    }

    private func endGesture() {
        start = nil
        rotation = 0
        translation = .zero
    }

    private func update(_ sender: UIGestureRecognizer) {
        let base = start ?? pose
        if sender.state == .cancelled || sender.state == .failed {
            pose = base
            endGesture()
            display()
            return
        }
        start = base
        pose = base.rotated(by: rotation, around: pivot, translation: translation, snapping: rotation != 0)
            .confined(to: bounds)
        display()
        guard sender.state == .ended else { return }
        let other: UIGestureRecognizer = sender === pan ? turn : pan
        guard other.state != .changed, other.state != .began else { return }
        endGesture()
        if let saved = RulerGeometry.Position(pose, in: bounds),
           let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.positionKey)
        }
    }
}
