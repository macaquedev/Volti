import PencilKit
import UIKit

/// Keep freehand strokes on PencilKit's own path so the eraser,
/// selection and undo all see the same drawing as the PDF writer.
final class BrushCanvas: PKCanvasView {
    /// A modal stamp drawing must never add undo steps to the open score.
    var localHistory: UndoManager?
    override var undoManager: UndoManager? { localHistory ?? super.undoManager }

    private var fixed: PKInkingTool?
    private var pressure: PKInkingTool?
    private var customFingerInk = false

    /// PencilKit continues to receive the Pencil and pointer. The timed
    /// finger tracker must be the sole producer of direct-touch ink.
    func setInput(pencilOnly: Bool, customFingerInk: Bool? = nil) {
        if let customFingerInk { self.customFingerInk = customFingerInk }
        drawingPolicy = pencilOnly ? .pencilOnly : .anyInput
        var types: [UITouch.TouchType] = [.pencil]
        if !pencilOnly {
            types.append(.indirectPointer)
            if !self.customFingerInk { types.append(.direct) }
        }
        drawingGestureRecognizer.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
    }

    func setBrush(color: UIColor, diameter: CGFloat, variable: Bool) {
        let fixed = PKInkingTool(.monoline, color: color, width: diameter / 2)
        self.fixed = fixed
        pressure = variable ? PKInkingTool(.pen, color: color, width: diameter) : nil
        tool = fixed
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit != nil, let pressure, let fixed, let ink = tool as? PKInkingTool,
           let touch = event?.allTouches?.first(where: { $0.phase == .began }) {
            let next = touch.type == .pencil ? pressure : fixed
            if next.ink.inkType != ink.ink.inkType { tool = next }
        }
        return hit
    }
}
