import SwiftUI

/// A box stays visible for the entire annotation session. Only the active
/// box takes keyboard input, and only the text tool enables hit testing.
@MainActor
final class AnnotationTextBox: UIView, UITextViewDelegate {
    enum Action { case edit, format, layers, delete, done }

    private let model: AnnotationModel
    private(set) var mark: AnnotationMark
    var onAction: ((Action) -> Void)?

    private let text = UITextView(usingTextLayoutManager: false)
    private let move = UIView()
    private let resize = UIView()
    private let more = UIButton(type: .system)
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
    private var dragOrigin: AnnotationMark?
    private var pageScale: CGFloat = 1
    var hasPendingEdit: Bool { active || dragOrigin != nil }
    private var active = false
    private var applying = false

    init(mark: AnnotationMark, model: AnnotationModel) {
        self.mark = mark
        self.model = model
        super.init(frame: .zero)
        overrideUserInterfaceStyle = Theme.annotationBarScheme == .light ? .light : .dark
        tintColor = UIColor(Theme.annotationBar.accent)
        // The score and overlapping boxes remain visible through the editor.
        layer.cornerRadius = 5
        backgroundColor = UIColor.black.withAlphaComponent(0.0625)
        addGestureRecognizer(tap)

        text.backgroundColor = .clear
        text.textAlignment = .left
        text.isScrollEnabled = false
        text.textContainer.lineFragmentPadding = 0
        text.autocapitalizationType = .sentences
        text.accessibilityIdentifier = "annotation.text.field"
        text.delegate = self
        addSubview(text)

        for handle in [move, resize] {
            handle.bounds.size = CGSize(width: 32, height: 32)
            handle.backgroundColor = UIColor.white.withAlphaComponent(0.8)
            handle.layer.cornerRadius = 16
            handle.layer.borderColor = tintColor.cgColor
            handle.layer.borderWidth = 2
            handle.isAccessibilityElement = true
            handle.accessibilityLabel = handle === move ? "Move text box" : "Resize text box"
            handle.accessibilityIdentifier = handle === move ? "annotation.text.typingMove" : "annotation.text.typingResize"
            let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            pan.maximumNumberOfTouches = 1
            handle.addGestureRecognizer(pan)
            addSubview(handle)
        }

        more.bounds.size = CGSize(width: 40, height: 40)
        more.setImage(UIImage(systemName: "ellipsis.circle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 28)), for: .normal)
        more.accessibilityLabel = "Text options"
        more.accessibilityIdentifier = "annotation.text.more"
        more.tintAdjustmentMode = .normal
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [
            action(.format, "Format…", "textformat"),
            action(.layers, "Layers…", "square.3.layers.3d"),
            UIMenu(title: "Delete…", image: UIImage(systemName: "trash"), options: .destructive, children: [
                action(.delete, "Delete", "trash"), UIAction(title: "Cancel", image: UIImage(systemName: "trash.slash")) { _ in },
            ]),
        ])
        addSubview(more)
        setActive(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func action(_ kind: Action, _ title: String, _ symbol: String) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol),
                 attributes: kind == .delete ? .destructive : []) { [weak self] _ in
            self?.onAction?(kind)
        }
    }

    private func accessory() -> UIToolbar {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        func item(_ kind: Action, _ label: String, _ symbol: String) -> UIBarButtonItem {
            let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: action(kind, label, symbol))
            item.accessibilityLabel = label
            item.accessibilityIdentifier = "annotation.text.bar.\(label.lowercased())"
            return item
        }
        bar.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            item(.layers, "Layers", "square.3.layers.3d"),
            item(.format, "Format", "textformat"),
            item(.delete, "Delete", "trash"),
            item(.done, "Done", "checkmark"),
        ]
        return bar
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || [move, resize, more].contains {
            !$0.isHidden && $0.frame.contains(point)
        }
    }

    @objc private func tapped() { onAction?(.edit) }

    func update(_ current: AnnotationMark, scale: CGFloat, handles: Bool) {
        let needsLayout = mark != current || scale != pageScale || bounds.isEmpty
        if mark != current { dragOrigin = nil }
        mark = current
        pageScale = scale
        isUserInteractionEnabled = handles
        move.isHidden = !handles
        resize.isHidden = !handles || active
        if needsLayout, dragOrigin == nil { display(current) }
    }

    func setActive(_ value: Bool) {
        active = value
        tap.isEnabled = !value
        move.alpha = value ? 0.125 : 1
        resize.isHidden = value || !isUserInteractionEnabled
        more.isHidden = !value
        text.isUserInteractionEnabled = value
        if value {
            // The iPad's ellipsis menu keeps every action beside the box,
            // including when a hardware keyboard is in use.
            text.inputAccessoryView = traitCollection.userInterfaceIdiom == .pad ? nil : accessory()
            text.becomeFirstResponder()
        } else {
            text.resignFirstResponder()
        }
    }

    private func display(_ value: AnnotationMark) {
        applying = true
        defer { applying = false }
        let layout = AnnotationTextLayout(value)
        let box = layout.box
        let scale = CGAffineTransform(scaleX: pageScale, y: pageScale)
        transform = (value.orientation?.linear ?? .identity).concatenating(scale)
        bounds.size = box.size
        center = CGPoint(x: box.midX, y: box.midY).applying(value.localToPage).applying(scale)
        text.frame = bounds
        text.textContainerInset = layout.insets
        if text.font != value.font { text.font = value.font }
        text.textColor = RGBA(hex: value.colour).uiColor
        // Do not disturb an insertion point, selection or marked text when the
        // model sends the editor's own edit back during a redraw.
        if text.text != value.content {
            text.text = value.content
            text.undoManager?.removeAllActions(withTarget: text)
        }
        let y = AnnotationTextLayout.handleY
        move.center = CGPoint(x: 0, y: y)
        resize.center = CGPoint(x: box.width, y: y)
        more.center = CGPoint(x: box.width + 20, y: y)
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            dragOrigin = mark
        case .changed, .ended:
            guard var changed = dragOrigin else { return }
            let delta = gesture.translation(in: superview)
            if gesture.view === resize {
                let box = AnnotationTextLayout(changed).box
                // A legacy centred box adopts a top-left anchor when first resized.
                let start = box.origin.applying(changed.localToPage)
                let local = delta.applying((changed.orientation?.linear ?? .identity).inverted())
                changed.x = start.x
                changed.y = start.y
                changed.textWidth = max(AnnotationTextLayout.minimumWidth, box.width + local.x / pageScale)
            } else {
                changed.x += delta.x / pageScale
                changed.y += delta.y / pageScale
            }
            if gesture.state == .ended {
                dragOrigin = nil
                commit(changed)
            } else {
                display(changed)
            }
        default:
            dragOrigin = nil
            display(mark)
        }
    }

    private func commit(_ updated: AnnotationMark) {
        guard updated != mark, model.isEditing, model.activeLayerID == mark.layerID, model.editingPage == mark.page,
              model.editText(mark, replacingWith: updated) else {
            display(mark)
            return
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        guard active, !applying else { return }
        var changed = mark
        changed.content = textView.text
        commit(changed)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
        guard textView.markedTextRange == nil, let current = textView.text,
              let adjusted = AnnotationToolSettings.overridingPeriod(in: current, range: range, replacement: replacement)
        else { return true }
        textView.text = adjusted
        textView.selectedRange = NSRange(location: range.location + 2, length: 0)
        textViewDidChange(textView)
        return false
    }
}
