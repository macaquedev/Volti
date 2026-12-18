import SwiftUI
import UIKit

/// The first finger carries the stack and additional fingers pick up pages.
/// Shift keeps the same stack alive between successive pointer clicks.
struct RearrangementInput: UIViewRepresentable {
    enum Event {
        case preview(UUID), lift(UUID, CGPoint), add(UUID)
        case down(CGPoint), move(CGPoint), up(CGPoint)
        case release, cancel
    }

    let active: Bool
    let cards: [UUID: RearrangementGrid.Slot]
    let handle: (Event) -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isMultipleTouchEnabled = true
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.handle = handle
        view.cards = cards
        view.active = active
    }

    final class Surface: UIView {
        var handle: (Event) -> Void = { _ in }
        var cards: [UUID: RearrangementGrid.Slot] = [:]
        var active = false {
            didSet { if active != oldValue { updateFocus() } }
        }
        private var shifts: Set<UIKeyboardHIDUsage> = []
        private var pointer: UITouch?
        private var start: CGPoint = .zero
        private var usesShift = false
        private var waiting: UUID?
        private var hold: Task<Void, Never>?
        private weak var scrollView: UIScrollView?

        override var canBecomeFirstResponder: Bool { active }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Waiting for the scroll view's tap delay loses the first part of
            // a quick sideways drag. Keep vertical panning native.
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            scrollView = ancestor as? UIScrollView
            scrollView?.delaysContentTouches = false
            updateFocus()
        }

        private func updateFocus() {
            if active, window != nil { becomeFirstResponder() }
            else {
                shifts.removeAll()
                reset()
                if isFirstResponder { resignFirstResponder() }
            }
        }

        private func reset() {
            hold?.cancel()
            hold = nil
            waiting = nil
            pointer = nil
            usesShift = false
        }

        private func thumbnail(at point: CGPoint) -> UUID? {
            cards.first {
                $0.value.frame.contains(point) && point.y < $0.value.frame.maxY - RearrangementGrid.toolbarHeight
            }?.key
        }

        private func shifted(_ event: UIEvent?) -> Bool {
            event?.buttonMask.contains(.primary) == true &&
                (event?.modifierFlags.contains(.shift) == true || !shifts.isEmpty)
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard active, let event, event.type == .touches, super.point(inside: point, with: event) else { return false }
            return shifted(event) || thumbnail(at: point) != nil
        }

        private func lift() {
            guard let waiting else { return }
            self.waiting = nil
            hold?.cancel()
            handle(.lift(waiting, start))
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                let point = touch.location(in: self)
                if pointer != nil {
                    if !usesShift, let id = thumbnail(at: point) {
                        lift()
                        handle(.add(id))
                    }
                    continue
                }

                pointer = touch
                start = point
                usesShift = shifted(event)
                if usesShift {
                    handle(.down(point))
                } else {
                    waiting = thumbnail(at: point)
                    hold = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(275))
                        if !Task.isCancelled { self?.lift() }
                    }
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let pointer, touches.contains(pointer) else { return }
            let point = pointer.location(in: self)
            if waiting != nil {
                let dx = abs(point.x - start.x), dy = abs(point.y - start.y)
                guard hypot(dx, dy) >= RearrangementGrid.Drag.threshold else { return }
                if dy > dx, let scrollView, scrollView.contentSize.height > scrollView.bounds.height {
                    reset()
                    return
                }
            }
            lift()
            handle(.move(point))
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let pointer, touches.contains(pointer) else { return }
            defer { reset() }
            let point = pointer.location(in: self)
            if let waiting {
                if thumbnail(at: point) == waiting { handle(.preview(waiting)) }
            } else {
                handle(.up(point))
                if !usesShift || shifts.isEmpty { handle(.release) }
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            reset()
            handle(.cancel)
        }

        private func shiftCodes(_ presses: Set<UIPress>) -> Set<UIKeyboardHIDUsage> {
            Set(presses.compactMap(\.key?.keyCode).filter { $0 == .keyboardLeftShift || $0 == .keyboardRightShift })
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let codes = shiftCodes(presses)
            guard !codes.isEmpty else { return super.pressesBegan(presses, with: event) }
            shifts.formUnion(codes)
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let codes = shiftCodes(presses)
            guard !codes.isEmpty else { return super.pressesEnded(presses, with: event) }
            shifts.subtract(codes)
            if shifts.isEmpty, pointer == nil { handle(.release) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let codes = shiftCodes(presses)
            guard !codes.isEmpty else { return super.pressesCancelled(presses, with: event) }
            shifts.subtract(codes)
            reset()
            handle(.cancel)
        }
    }
}
