import PencilKit
import SwiftUI
import UIKit

/// PencilKit clips a stroke before applying its transform. Intersect the lasso
/// with that existing mask so a move never restores previously erased ink.
@MainActor
enum LassoInk {
    static func partition(_ strokes: [PKStroke], in outline: CGPath) -> (inside: [PKStroke], outside: [PKStroke]) {
        var inside: [PKStroke] = []
        var outside: [PKStroke] = []
        let bounds = outline.boundingBoxOfPath
        for stroke in strokes {
            let transform = stroke.transform
            let determinant = transform.a * transform.d - transform.b * transform.c
            guard bounds.intersects(stroke.renderBounds), determinant.isFinite, determinant != 0 else {
                outside.append(stroke)
                continue
            }
            var inverse = transform.inverted()
            guard let local = outline.copy(using: &inverse) else {
                outside.append(stroke)
                continue
            }
            let area = CGPath(rect: stroke.renderBounds.applying(inverse), transform: nil)
            let visible = stroke.mask.map { mask in
                area.intersection(mask.cgPath.normalized(using: mask.usesEvenOddFillRule ? .evenOdd : .winding))
            } ?? area
            guard let selected = fragment(of: stroke, in: visible.intersection(local)) else {
                outside.append(stroke)
                continue
            }
            guard let remainder = fragment(of: stroke, in: visible.subtracting(local)) else {
                inside.append(stroke)
                continue
            }
            inside.append(selected)
            outside.append(remainder)
        }
        return (inside, outside)
    }

    /// Approximate the visible area in view points. A short clipped fragment
    /// contributes only its own length, not the length of the entire path.
    static func coverage(of stroke: PKStroke) -> Double {
        let path = stroke.path
        guard let first = path.first else { return 0 }
        let t = stroke.transform
        let scale = abs(t.a * t.d - t.b * t.c)
        let ranges = stroke.mask == nil ? [CGFloat.zero...CGFloat(path.count - 1)] : stroke.maskedPathRanges
        var area: CGFloat = 0
        for range in ranges {
            var previous = path.interpolatedPoint(at: range.lowerBound)
            var cursor = range.lowerBound
            while cursor < range.upperBound {
                cursor = min(cursor.rounded(.down) + 1, range.upperBound)
                let point = path.interpolatedPoint(at: cursor)
                let length = hypot(point.location.x - previous.location.x, point.location.y - previous.location.y)
                area += length * (point.size.width + previous.size.width) * 0.5
                previous = point
            }
        }
        return max(area, first.size.width * first.size.height) * scale
    }

    // PencilKit can reuse a render for the previous mask or ink when paths
    // share storage. Undo needs the original intact, including its brush key.
    static func rebuilt(_ stroke: PKStroke, ink: PKInk, mask: UIBezierPath?) -> PKStroke {
        let path = PKStrokePath(controlPoints: stroke.path, creationDate: stroke.path.creationDate)
        return PKStroke(ink: ink, path: path, transform: stroke.transform, mask: mask, randomSeed: stroke.randomSeed)
    }

    private static func fragment(of stroke: PKStroke, in mask: CGPath) -> PKStroke? {
        guard !mask.isEmpty else { return nil }
        let result = rebuilt(stroke, ink: stroke.ink, mask: UIBezierPath(cgPath: mask))
        if !result.maskedPathRanges.isEmpty { return result }

        // A mask can cover just the edge of a wide nib, a dot, or nothing but
        // empty space between curves. Probe alpha only for this ambiguous case.
        // The probe never becomes part of the drawing or the clipboard.
        let rect = mask.boundingBoxOfPath.applying(stroke.transform).intersection(stroke.renderBounds).integral
        guard !rect.isEmpty else { return nil }
        let scale = min(2, 512 / max(rect.width, rect.height))
        let drawing = PKDrawing(strokes: [result])
        if let image = drawing.image(from: rect, scale: scale).cgImage, RasterImage.isTransparent(image) {
            return nil
        }
        return result
    }
}

/// Content picked up by the lasso in view coordinates. The canvas hides
/// lifted strokes, and text and stamp previews retain their original positions here.
@MainActor
struct LiftedSelection {
    let pageWidth: CGFloat
    let outline: CGPath
    var originalDrawing: PKDrawing
    let strokes: [PKStroke]
    let pixels: CGImage?
    let pixelOutline: CGPath?
    let pixelRect: CGRect
    let pixelsPerPoint: CGFloat
    var marks: [AnnotationMark] = []
    var offset: CGPoint = .zero
    var adjustment: HSBA?
    /// A duplicate or paste: nothing is cut from where it came from, and dropping it always changes the page.
    var isCopy = false

    var hasChanges: Bool { hypot(offset.x, offset.y) >= 0.5 || adjustment != nil || isCopy }

    var shownStrokes: [PKStroke] {
        guard let adjustment else { return strokes }
        return strokes.map { stroke in
            let colour = RGBA(hsb: adjustment.applied(toOpacity: RGBA(stroke.ink.color).alpha))
            return LassoInk.rebuilt(stroke, ink: PKInk(stroke.ink.inkType, color: colour.uiColor),
                                    mask: stroke.mask?.copy() as? UIBezierPath)
        }
    }

    var shownPixels: CGImage? {
        guard let pixels, let adjustment else { return pixels }
        return RasterImage.edited(pixels) { context in
            context.setBlendMode(.sourceIn)
            context.setFillColor(RGBA(hsb: adjustment).uiColor.cgColor)
            context.fill(RasterImage.bounds(of: pixels))
        } ?? pixels
    }

    var shownStamps: [AnnotationMark] {
        let stamps = marks.filter { $0.kind == .stamp }
        guard let adjustment else { return stamps }
        return stamps.map { stamp in
            var changed = stamp
            let alpha = stamp.tinted == false ? 1 : RGBA(hex: stamp.colour).alpha
            changed.colour = RGBA(hsb: adjustment.applied(toOpacity: alpha)).hex
            changed.tinted = true
            return changed
        }
    }

    var palette: SelectionPalette {
        var palette = SelectionPalette()
        for stroke in strokes {
            palette.add(RGBA(stroke.ink.color).hsb, area: LassoInk.coverage(of: stroke))
        }
        let scale = pageWidth / AnnotationSpace.width
        for stamp in marks where stamp.kind == .stamp {
            let colour = stamp.tinted == false ? RGBA.black : RGBA(hex: stamp.colour)
            let side = stamp.size * scale
            palette.add(colour.hsb, area: side * side)
        }
        if let pixels { palette.includePixels(RasterImage.selectionColour(pixels)) }
        return palette
    }

    var bounds: CGRect { outline.boundingBoxOfPath.offsetBy(dx: offset.x, dy: offset.y) }

    /// Only the transient layer is flattened. Saving, copying and undo all
    /// use the original stroke paths and stamp records.
    func preview(transform: CGAffineTransform, scale: CGFloat) -> (UIImage?, CGRect) {
        let stamps = shownStamps
        let drawing = PKDrawing(strokes: shownStrokes)
        var rect = drawing.strokes.isEmpty ? CGRect.null : drawing.bounds
        for stamp in stamps {
            rect = rect.union(AnnotationRenderer.markBounds(stamp).applying(transform))
        }
        guard !rect.isEmpty, rect.width.isFinite, rect.height.isFinite else { return (nil, .zero) }
        let renderScale = min(scale, 4096 / max(rect.width, rect.height))
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            let ink = drawing.strokes.isEmpty ? nil : drawing.image(from: rect, scale: renderScale)
            if stamps.isEmpty {
                image = ink
            } else {
                let format = UIGraphicsImageRendererFormat()
                format.scale = renderScale
                image = UIGraphicsImageRenderer(bounds: rect, format: format).image { _ in
                    ink?.draw(in: rect)
                    for stamp in stamps { AnnotationRenderer.draw(stamp, transform: transform) }
                }
            }
        }
        return (image, rect)
    }

    /// View bounds can change between pages. Convert using page width just like
    /// persisted annotations, retaining original pixel data at full resolution.
    func clipboardCopy(for width: CGFloat) -> LiftedSelection? {
        guard pageWidth > 0, width > 0 else { return nil }
        let ratio = width / pageWidth
        var scale = CGAffineTransform(scaleX: ratio, y: ratio)
        guard let path = outline.copy(using: &scale) else { return nil }
        return LiftedSelection(
            pageWidth: width, outline: path, originalDrawing: PKDrawing(),
            strokes: PKDrawing(strokes: shownStrokes).transformed(using: scale).strokes,
            pixels: shownPixels, pixelOutline: pixelOutline, pixelRect: pixelRect,
            pixelsPerPoint: pixelsPerPoint / ratio, marks: shownStamps, offset: offset.applying(scale), isCopy: true)
    }

    func copied(offset newOffset: CGPoint, drawing: PKDrawing) -> LiftedSelection {
        LiftedSelection(
            pageWidth: pageWidth, outline: outline, originalDrawing: drawing, strokes: shownStrokes, pixels: shownPixels,
            pixelOutline: pixelOutline, pixelRect: pixelRect, pixelsPerPoint: pixelsPerPoint,
            marks: shownStamps, offset: newOffset, isCopy: true)
    }
}

/// The small pill forScore shows under a lasso selection: Duplicate, Copy, Cut, Adjust, Clear, or Paste and Return.
final class LassoPopupView: UIView {
    enum Action { case duplicate, copy, cut, adjust, clear, paste, returnToOrigin }

    var onAction: ((Action) -> Void)?
    var onAdjust: ((HSBA) -> Void)?
    var onResize: (() -> Void)?
    var adjustment: HSBA? {
        didSet { adjustButton?.isEnabled = adjustment != nil }
    }

    private weak var adjustButton: UIButton?
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialLight))
    private let content = UIView()

    init(pasteOnly: Bool) {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        blur.layer.cornerRadius = 22
        blur.clipsToBounds = true
        addSubview(blur)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.06
        layer.shadowRadius = 10
        blur.layer.borderColor = UIColor.black.withAlphaComponent(0.11).cgColor
        blur.layer.borderWidth = 0.5
        blur.contentView.addSubview(content)
        accessibilityIdentifier = "annotation.lasso.popup"
        showButtons(pasteOnly: pasteOnly)
        blur.frame = CGRect(origin: .zero, size: bounds.size)
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    required init?(coder: NSCoder) { fatalError() }

    private func resize(to size: CGSize) {
        let origin = frame.origin
        frame = CGRect(origin: origin, size: size)
        content.frame = CGRect(origin: .zero, size: size)
    }

    private func showButtons(pasteOnly: Bool) {
        content.subviews.forEach { $0.removeFromSuperview() }
        let clipboard = "doc.on.clipboard"
        let items: [(String, String, Action)] = pasteOnly
            ? [
                (clipboard, "Paste", .paste),
                ("return", "Return to Original Position", .returnToOrigin),
            ]
            : [
                ("plus.square.on.square", "Duplicate", .duplicate),
                (clipboard, "Copy", .copy),
                ("scissors", "Cut", .cut),
                ("slider.horizontal.3", "Adjust", .adjust),
                ("xmark", "Clear", .clear),
            ]
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        for (symbol, label, action) in items {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)), for: .normal)
            button.tintColor = .label
            button.accessibilityLabel = label
            button.accessibilityIdentifier = "annotation.lasso.\(label.lowercased())"
            if action == .adjust {
                adjustButton = button
                button.isEnabled = adjustment != nil
            }
            button.addAction(UIAction { [weak self, weak button] _ in
                if action == .returnToOrigin { button?.isEnabled = false }
                if action == .adjust { self?.showAdjust() }
                self?.onAction?(action)
            }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
        let width = CGFloat(items.count) * 48 + (pasteOnly ? 12 : 4)
        resize(to: CGSize(width: width, height: 48))
        stack.frame = content.bounds.insetBy(dx: 2, dy: 0)
        content.addSubview(stack)
    }

    private func showAdjust() {
        guard let adjustment else { return }
        content.subviews.forEach { $0.removeFromSuperview() }
        let rows: [(String, WritableKeyPath<HSBA, Double>)] = [
            ("Hue", \.hue), ("Saturation", \.saturation), ("Brightness", \.brightness), ("Opacity", \.opacity),
        ]
        let rowHeight: CGFloat = 44
        resize(to: CGSize(width: 292, height: 18 + CGFloat(rows.count) * rowHeight))
        blur.layer.cornerRadius = 28
        blur.layer.cornerCurve = .continuous
        for (index, row) in rows.enumerated() {
            let frame = CGRect(x: 10, y: 9 + CGFloat(index) * rowHeight, width: bounds.width - 20, height: rowHeight)
            let slider = AdjustmentRow(frame: frame, title: row.0, value: adjustment[keyPath: row.1])
            slider.onChange = { [weak self] value in
                guard let self, var current = self.adjustment else { return }
                current[keyPath: row.1] = value
                self.adjustment = current
                onAdjust?(current)
            }
            content.addSubview(slider)
        }
        onResize?()
        onAdjust?(adjustment)
        UIAccessibility.post(notification: .layoutChanged, argument: content.subviews.first)
    }

    /// The whole row tracks relative motion. Touching the rail alone leaves the value unchanged.
    private final class AdjustmentRow: UIView {
        var onChange: ((Double) -> Void)?
        private let fill = UIView()
        private var value: Double
        private var startValue: Double = 0

        init(frame: CGRect, title: String, value: Double) {
            self.value = value
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityTraits = .adjustable
            accessibilityLabel = title
            accessibilityIdentifier = "annotation.lasso.adjust.\(title.lowercased())"

            let label = UILabel(frame: CGRect(x: 0, y: 1, width: bounds.width, height: 16))
            label.text = title
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            addSubview(label)

            let rail = UIView(frame: CGRect(x: 0, y: 24.5, width: bounds.width, height: 7))
            rail.backgroundColor = UIColor.black.withAlphaComponent(0.10)
            rail.layer.cornerRadius = rail.bounds.height / 2
            rail.clipsToBounds = true
            addSubview(rail)
            fill.frame = rail.bounds
            fill.layer.cornerRadius = rail.layer.cornerRadius
            fill.backgroundColor = UIColor(Theme.panel.accent).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
            rail.addSubview(fill)
            updateDisplay()

            let pan = AnnotationPan(target: self, action: #selector(drag(_:)))
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
        }

        required init?(coder: NSCoder) { fatalError() }

        @objc private func drag(_ pan: AnnotationPan) {
            switch pan.state {
            case .began: startValue = value
            case .changed, .ended: break
            case .cancelled:
                setValue(startValue)
                return
            default: return
            }
            guard let origin = pan.origin else { return }
            let distance = pan.location(in: self).x - origin.x
            setValue(HSBA.dragged(from: startValue, by: distance, width: bounds.width))
        }

        override func accessibilityIncrement() { setValue(value + 0.01) }
        override func accessibilityDecrement() { setValue(value - 0.01) }

        private func setValue(_ proposed: Double) {
            let next = min(1, max(0, proposed))
            guard next != value else { return }
            value = next
            updateDisplay()
            onChange?(next)
        }

        private func updateDisplay() {
            fill.frame.size.width = HSBA.fillWidth(for: value, width: bounds.width)
            accessibilityValue = value.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}
