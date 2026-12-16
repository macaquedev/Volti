import CoreImage
import PencilKit
import UIKit

/// Content picked up by the lasso in view coordinates. The canvas hides
/// lifted strokes, and text and stamp previews retain their original positions here.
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
    var adjustment = SelectionAdjustment()
    /// A duplicate or paste: nothing is cut from where it came from, and dropping it always changes the page.
    var isCopy = false

    var hasChanges: Bool { hypot(offset.x, offset.y) >= 0.5 || !adjustment.isIdentity || isCopy }
    var shownStrokes: [PKStroke] { adjustment.apply(to: strokes) }
    var shownPixels: CGImage? { pixels.map { adjustment.apply(to: $0) } }
    var bounds: CGRect { outline.boundingBoxOfPath.offsetBy(dx: offset.x, dy: offset.y) }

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
            pixelsPerPoint: pixelsPerPoint / ratio, offset: offset.applying(scale), isCopy: true)
    }

    func copied(offset newOffset: CGPoint, drawing: PKDrawing) -> LiftedSelection {
        LiftedSelection(
            pageWidth: pageWidth, outline: outline, originalDrawing: drawing, strokes: shownStrokes, pixels: shownPixels,
            pixelOutline: pixelOutline, pixelRect: pixelRect, pixelsPerPoint: pixelsPerPoint, offset: newOffset, isCopy: true)
    }
}

/// forScore's Adjust popover: four sliders resting at the middle, which leaves the selection as drawn.
struct SelectionAdjustment: Equatable {
    var hue = 0.5
    var saturation = 0.5
    var brightness = 0.5
    var opacity = 0.5

    var isIdentity: Bool { self == SelectionAdjustment() }
    private var alpha: CGFloat { CGFloat(min(1, opacity * 2)) }

    func apply(to colour: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard colour.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return colour }
        let shifted = (h + CGFloat(hue - 0.5)).truncatingRemainder(dividingBy: 1)
        return UIColor(
            hue: shifted < 0 ? shifted + 1 : shifted,
            saturation: min(1, s * CGFloat(saturation * 2)),
            brightness: min(1, max(0, b + CGFloat(brightness - 0.5))),
            alpha: a * alpha)
    }

    func apply(to strokes: [PKStroke]) -> [PKStroke] {
        guard !isIdentity else { return strokes }
        return strokes.map { stroke in
            var changed = stroke
            changed.ink = PKInk(stroke.ink.inkType, color: apply(to: stroke.ink.color))
            return changed
        }
    }

    private static let context = CIContext()

    func apply(to image: CGImage) -> CGImage {
        guard !isIdentity else { return image }
        var result = CIImage(cgImage: image)
        if let filter = CIFilter(name: "CIHueAdjust") {
            filter.setValue(result, forKey: kCIInputImageKey)
            filter.setValue((hue - 0.5) * 2 * .pi, forKey: kCIInputAngleKey)
            result = filter.outputImage ?? result
        }
        if let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(result, forKey: kCIInputImageKey)
            filter.setValue(saturation * 2, forKey: kCIInputSaturationKey)
            filter.setValue(brightness - 0.5, forKey: kCIInputBrightnessKey)
            result = filter.outputImage ?? result
        }
        if let filter = CIFilter(name: "CIColorMatrix") {
            filter.setValue(result, forKey: kCIInputImageKey)
            filter.setValue(CIVector(x: 0, y: 0, z: 0, w: alpha), forKey: "inputAVector")
            result = filter.outputImage ?? result
        }
        return Self.context.createCGImage(result, from: CIImage(cgImage: image).extent) ?? image
    }
}

/// The small pill forScore shows under a lasso selection: Duplicate, Copy, Cut, Adjust, Clear, or Paste and Return.
final class LassoPopupView: UIView {
    enum Action { case duplicate, copy, cut, adjust, clear, paste, returnToOrigin }

    var onAction: ((Action) -> Void)?
    var onAdjust: ((SelectionAdjustment) -> Void)?
    private var adjustment = SelectionAdjustment()
    private let content = UIView()

    init(pasteOnly: Bool) {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .light
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialLight))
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
        let items: [(String, String, Action)] = pasteOnly
            ? [
                ("doc.on.doc.fill", "Paste", .paste),
                ("return", "Return to Original Position", .returnToOrigin),
            ]
            : [
                ("plus.square.on.square", "Duplicate", .duplicate),
                ("doc.on.doc.fill", "Copy", .copy),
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
            button.addAction(UIAction { [weak self, weak button] _ in
                if action == .returnToOrigin { button?.isEnabled = false }
                if action == .adjust { self?.showAdjust() }
                self?.onAction?(action)
            }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
        let width = CGFloat(items.count) * 48 + (pasteOnly ? 12 : 4)
        resize(to: CGSize(width: width, height: 48))
        stack.frame = content.bounds.insetBy(dx: 4, dy: 0)
        content.addSubview(stack)
    }

    private func showAdjust() {
        content.subviews.forEach { $0.removeFromSuperview() }
        let rows: [(String, WritableKeyPath<SelectionAdjustment, Double>)] = [
            ("Hue", \.hue), ("Saturation", \.saturation), ("Brightness", \.brightness), ("Opacity", \.opacity),
        ]
        resize(to: CGSize(width: 250, height: 20 + CGFloat(rows.count) * 36))
        for (index, row) in rows.enumerated() {
            let y = 10 + CGFloat(index) * 36
            let label = UILabel(frame: CGRect(x: 14, y: y, width: 220, height: 14))
            label.text = row.0
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            let slider = UISlider(frame: CGRect(x: 12, y: y + 14, width: 226, height: 18))
            slider.value = Float(adjustment[keyPath: row.1])
            slider.accessibilityLabel = row.0
            slider.accessibilityIdentifier = "annotation.lasso.adjust.\(row.0.lowercased())"
            slider.addAction(UIAction { [weak self, weak slider] _ in
                guard let self, let slider else { return }
                adjustment[keyPath: row.1] = Double(slider.value)
                onAdjust?(adjustment)
            }, for: .valueChanged)
            content.addSubview(label)
            content.addSubview(slider)
        }
    }
}
