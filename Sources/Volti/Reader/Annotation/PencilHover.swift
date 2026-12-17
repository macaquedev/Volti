import PencilKit
import UIKit

extension Notification.Name {
    static let pencilPresetPicker = Notification.Name("Volti.pencilPresetPicker")
}

/// Finger shortcuts are eligible only while a Pencil is hovering over a pen.
@MainActor
final class PencilHover: NSObject, UIGestureRecognizerDelegate {
    private let model: AnnotationModel
    private weak var canvas: BrushCanvas?
    private let indicator = UIView()
    private var initialSize: Double?

    init(model: AnnotationModel, canvas: BrushCanvas) {
        self.model = model
        self.canvas = canvas
        super.init()
        indicator.isUserInteractionEnabled = false
        indicator.isHidden = true
        canvas.addSubview(indicator)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(track(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        hover.delegate = self
        canvas.addGestureRecognizer(hover)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(resized(_:)))
        for gesture in [tap, pinch] as [UIGestureRecognizer] {
            install(gesture, on: canvas)
        }
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            install(swipe, on: canvas)
        }
    }

    private func install(_ gesture: UIGestureRecognizer, on canvas: BrushCanvas) {
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        gesture.delegate = self
        canvas.addGestureRecognizer(gesture)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer is UIHoverGestureRecognizer { return true }
        guard !indicator.isHidden, model.isEditing else { return false }
        if gestureRecognizer is UITapGestureRecognizer { return tapAction != .off }
        if gestureRecognizer is UISwipeGestureRecognizer { return swipeAction != .off }
        return PencilPreferences.enabled(PencilPreferences.pinch)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIHoverGestureRecognizer && other is UIHoverGestureRecognizer
    }

    private var tapAction: PencilPreferences.Tap {
        UserDefaults.standard.string(forKey: PencilPreferences.tap).flatMap(PencilPreferences.Tap.init(rawValue:)) ?? .presets
    }

    private var swipeAction: PencilPreferences.Swipe {
        UserDefaults.standard.string(forKey: PencilPreferences.swipe).flatMap(PencilPreferences.Swipe.init(rawValue:)) ?? .history
    }

    func hide() {
        guard !indicator.isHidden else { return }
        indicator.isHidden = true
        canvas?.drawingPolicy = model.pencilOnly ? .pencilOnly : .anyInput
    }

    @objc private func track(_ gesture: UIHoverGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed, let canvas,
              let pen = model.selectedPreset, pen.kind == .pen || pen.kind == .highlighter,
              PencilPreferences.enabled(PencilPreferences.hover) else { hide(); return }
        if indicator.isHidden {
            canvas.drawingPolicy = .pencilOnly
            indicator.isHidden = false
        }
        indicator.bounds.size = CGSize(width: pen.width, height: pen.width)
        indicator.center = gesture.location(in: canvas)
        indicator.layer.cornerRadius = pen.width / 2
        indicator.backgroundColor = pen.colour.uiColor
    }

    @objc private func tapped() {
        switch tapAction {
        case .presets: NotificationCenter.default.post(name: .pencilPresetPicker, object: model)
        case .undo: model.undoManager?.undo()
        case .off: break
        }
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        let forward = gesture.direction == .right
        switch swipeAction {
        case .history:
            if forward { model.undoManager?.redo() } else { model.undoManager?.undo() }
        case .presets:
            guard let id = model.selectedPreset?.id,
                  let index = model.presets.firstIndex(where: { $0.id == id }) else { return }
            let next = index + (forward ? 1 : -1)
            if model.presets.indices.contains(next) { model.tool = .preset(model.presets[next].id) }
        case .off: break
        }
    }

    @objc private func resized(_ gesture: UIPinchGestureRecognizer) {
        guard var pen = model.selectedPreset, pen.kind == .pen || pen.kind == .highlighter else { return }
        if gesture.state == .began { initialSize = pen.width }
        guard gesture.state == .ended, let initialSize else { return }
        pen.brushSize = BrushSize.value(for: initialSize * gesture.scale)
        model.update(pen)
    }
}
