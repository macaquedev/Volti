import PencilKit
import UIKit

/// Keep fixed-width strokes on PencilKit's own path so the ruler, eraser,
/// selection and undo all see the same drawing as the PDF writer.
final class BrushCanvas: PKCanvasView {
    /// A modal stamp drawing must never add undo steps to the open score.
    var localHistory: UndoManager?
    override var undoManager: UndoManager? { localHistory ?? super.undoManager }

    private var fixed: PKInkingTool?
    private var pressure: PKInkingTool?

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
