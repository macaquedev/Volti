import Metal
import UIKit

@MainActor
final class PageCanvas: UIScrollView, UIScrollViewDelegate {
    static let maximumZoom: CGFloat = 5

    let renderToken = RenderToken()
    private(set) var geometry: SpreadGeometry
    var onDividerMoved: ((CGFloat?) -> Void)?
    private var turnIndicator: CAShapeLayer?
    private var dividerView: HalfPageDivider?
    private var dragOrigin: CGFloat?
    private var markers: [(dot: PageMarker, index: Int)] = []
    let pages: [Int]
    private let host = UIView()
    private(set) var slots: [UIImageView] = []
    private(set) var annotationSlots: [UIImageView] = []
    var onZoomSettled: ((PageCanvas) -> Void)?
    var onScrollSettled: ((PageCanvas) -> Void)?
    /// The curl's flap image for what the canvas currently shows, composed in the background.
    var preparedFlap: (inputs: FlapInputs, texture: MTLTexture)?

    init(frame: CGRect, pages: [Int], geometry: SpreadGeometry) {
        self.pages = pages
        self.geometry = geometry
        super.init(frame: frame)
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        panGestureRecognizer.allowedScrollTypesMask = .all
        bouncesZoom = true
        minimumZoomScale = 1
        maximumZoomScale = Self.maximumZoom
        delegate = self
        host.frame = CGRect(origin: .zero, size: geometry.content)
        addSubview(host)
        contentSize = geometry.content
        contentOffset = geometry.offset
        for frame in geometry.frames {
            let view = UIImageView(frame: frame)
            view.contentMode = .scaleToFill
            view.backgroundColor = Theme.page.paperUIColor
            host.addSubview(view)
            slots.append(view)
            let annotation = UIImageView(frame: frame)
            annotation.contentMode = .scaleToFill
            annotation.isUserInteractionEnabled = false
            host.addSubview(annotation)
            annotationSlots.append(annotation)
        }
        if let divider = geometry.divider {
            let guide = HalfPageDivider(width: geometry.content.width, y: divider)
            dividerView = guide
            host.addSubview(guide)
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragDivider(_:)))
            drag.maximumNumberOfTouches = 1
            guide.addGestureRecognizer(drag)
            panGestureRecognizer.require(toFail: drag)
            applyDivider(at: divider)
        } else if geometry.frames.count == 2 {
            host.addSubview(GutterShadow(frame: gutterFrame))
        } else if let point = geometry.indicatorPoint {
            let arrow = HalfPageDivider.indicator()
            arrow.position = point
            host.layer.addSublayer(arrow)
            turnIndicator = arrow
        }
    }

    func moveTurnIndicator(to point: CGPoint) {
        geometry.indicatorPoint = point
        turnIndicator?.position = point
    }

    func isDividerTouch(_ view: UIView?) -> Bool {
        guard let dividerView else { return false }
        return view?.isDescendant(of: dividerView) == true
    }

    @objc private func dragDivider(_ gesture: UIPanGestureRecognizer) {
        guard let first = geometry.frames.first, let current = geometry.divider else { return }
        switch gesture.state {
        case .began:
            dragOrigin = current
            gesture.setTranslation(.zero, in: host)
        case .changed, .ended:
            guard let origin = dragOrigin else { return }
            let guide = HalfTurnGuide(pageHeight: first.height, visibleHeight: bounds.height)
            let fraction = guide.fraction(at: origin + gesture.translation(in: host).y)
            applyDivider(at: guide.position(for: fraction))
            if gesture.state == .ended {
                dragOrigin = nil
                onDividerMoved?(fraction)
            }
        case .cancelled, .failed:
            if let dragOrigin { applyDivider(at: dragOrigin) }
            dragOrigin = nil
        default: break
        }
    }

    private func applyDivider(at y: CGFloat) {
        geometry.divider = y
        preparedFlap = nil
        dividerView?.move(to: y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in geometry.frames.indices {
            for views in [slots, annotationSlots] { clipToPage(views[index], on: index) }
        }
        for (dot, index) in markers { dot.isHidden = !clipToPage(dot, on: index) }
        CATransaction.commit()
    }

    @discardableResult
    private func clipToPage(_ view: UIView, on index: Int) -> Bool {
        let visible = geometry.visibleBounds(of: view.frame, on: index)
        if visible == view.bounds {
            view.layer.mask = nil
        } else {
            let mask = view.layer.mask ?? CALayer()
            mask.backgroundColor = UIColor.black.cgColor
            mask.frame = visible
            view.layer.mask = mask
        }
        return !visible.isEmpty
    }

    private var gutterFrame: CGRect {
        let spine = geometry.frames[1].minX
        let top = SpreadLayout.landscapeScrollTopPad
        return CGRect(x: spine - GutterShadow.halfWidth, y: top, width: 2 * GutterShadow.halfWidth,
                      height: geometry.content.height - top - SpreadLayout.landscapeScrollBottomPad)
    }

    deinit { renderToken.cancel() }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isZoomed: Bool { zoomScale > 1.01 }
    var maxOffsetX: CGFloat { max(0, contentSize.width - bounds.width) }
    var maxOffsetY: CGFloat { max(0, contentSize.height - bounds.height) }
    var isAtTop: Bool { contentOffset.y <= 1 }
    var isAtBottom: Bool { contentOffset.y >= maxOffsetY - 1 }

    func panTo(_ point: CGPoint) {
        contentOffset = CGPoint(x: min(maxOffsetX, max(0, point.x)), y: min(maxOffsetY, max(0, point.y)))
    }

    func scrollToTop(animated: Bool) { setContentOffset(CGPoint(x: contentOffset.x, y: 0), animated: animated) }
    func scrollToBottom(animated: Bool) { setContentOffset(CGPoint(x: contentOffset.x, y: maxOffsetY), animated: animated) }

    // Refitting under a disappearing toolbar must not carry the old pinch into the new canvas.
    private(set) var isResettingZoom = false

    func resetZoom(at offset: CGPoint? = nil) {
        guard isZoomed else { return }
        isResettingZoom = true
        zoom(to: CGRect(origin: offset ?? geometry.offset, size: bounds.size), animated: true)
    }

    /// The overlay spans the whole page, clipped to the slot, so ink keeps whole-page coordinates.
    func addEditingOverlay(_ overlay: UIView, onSlot index: Int) {
        guard slots.indices.contains(index) else { return }
        let clip = EditingClip(frame: slots[index].frame)
        clip.clipsToBounds = true
        clip.addSubview(overlay)
        host.addSubview(clip)
        // Rings stay above the ink. Only the active sheet can move or erase them.
        for marker in markers { host.bringSubviewToFront(marker.dot) }
    }

    /// Where the whole page lies inside its slot when the slot shows only `crop`.
    func wholePageFrame(onSlot index: Int, crop: CGRect) -> CGRect {
        PageCrop.paper(in: slots[index].bounds, showing: crop)
    }

    var isEditingAnnotations = false {
        didSet {
            panGestureRecognizer.minimumNumberOfTouches = isEditingAnnotations ? 2 : 1
            guard oldValue != isEditingAnnotations else { return }
            turnIndicator?.isHidden = isEditingAnnotations
            if !isEditingAnnotations { markerTool = nil }
            refreshMarkers()
        }
    }

    /// Only the active virtual page is editable, even when both slots share one PDF page.
    enum MarkerTool: Equatable { case move(Int), erase(Int) }
    var markerTool: MarkerTool? {
        didSet {
            if isEditingAnnotations, markerTool != oldValue { refreshMarkers() }
        }
    }

    private var markerSize: LinkSize = .medium
    private var refreshMarkers: () -> Void = {}

    func setMarkers(links: [PageLink], buttons: [PageButton], frames: [PageFrame], actions: MarkerActions,
                    size: LinkSize, contextualMenus: Bool) {
        markerSize = size
        // Reuse the most recent visible rows for tool changes without rebuilding the editor.
        refreshMarkers = { [weak self] in
            guard let self else { return }
            for marker in markers { marker.dot.removeFromSuperview() }
            markers.removeAll(keepingCapacity: true)
            for index in pages.indices {
                let diameter = size.diameter(forPageWidth: slots[index].frame.width)
                let frame = frames[index]
                let page = pages[index]
                @MainActor func editing(_ title: String, _ marker: ReaderStorage.Marker) -> PageMarker {
                    let dot = PageMarker.editing(title, erasing: self.markerTool == .erase(page)) {
                        actions.erase(marker)
                    }
                    if self.markerTool == .move(page) {
                        dot.enableMove { [weak self] drag, origin in
                            self?.moveMarker(drag, origin: origin, on: index, frame: frame) {
                                actions.move(marker, $0)
                            }
                        }
                    }
                    return dot
                }
                for link in links where frame.shows(page: link.fromPage, x: link.fromX, y: link.fromY) {
                    let dot = isEditingAnnotations
                        ? editing(link.markerTitle, .link(link))
                        : PageMarker.link(link, diameter: diameter, actions: actions, contextualMenus: contextualMenus)
                    place(dot, x: link.fromX, y: link.fromY, slot: index, frame: frame)
                }
                for button in buttons where frame.shows(page: button.page, x: button.x, y: button.y) {
                    let dot = isEditingAnnotations
                        ? editing(button.markerTitle, .button(button))
                        : PageMarker.button(button, diameter: diameter, actions: actions)
                    place(dot, x: button.x, y: button.y, slot: index, frame: frame)
                }
            }
        }
        refreshMarkers()
    }

    /// Follow the finger in unzoomed slot coordinates. Only the release stages a change.
    private func moveMarker(_ drag: UIPanGestureRecognizer, origin: CGPoint, on index: Int,
                            frame: PageFrame, commit: (CGPoint) -> Bool) {
        guard let dot = drag.view, dot.superview === host, dot.window != nil else { return }
        var center = origin
        if [.began, .changed, .ended].contains(drag.state), !isZooming,
           let unit = geometry.visibleUnitPoint(drag.location(in: slots[index]), on: index),
           let point = frame.paperPoint(at: unit) {
            if drag.state == .ended {
                if commit(point) { return }
            } else {
                center = drag.location(in: host)
            }
        }
        dot.center = center
        clipToPage(dot, on: index)
    }

    private func place(_ dot: PageMarker, x: Double, y: Double, slot index: Int, frame: PageFrame) {
        dot.center = position(x: x, y: y, slot: index, frame: frame)
        let visible = clipToPage(dot, on: index)
        guard visible || dividerView != nil else { return }
        dot.isHidden = !visible
        markers.append((dot, index))
        if let dividerView { host.insertSubview(dot, belowSubview: dividerView) }
        else { host.addSubview(dot) }
    }

    private func position(x: Double, y: Double, slot index: Int, frame: PageFrame) -> CGPoint {
        let slot = slots[index]
        let point = frame.viewPoint(x: x, y: y)
        return CGPoint(x: slot.frame.minX + slot.frame.width * point.x, y: slot.frame.minY + slot.frame.height * point.y)
    }

    /// Search selections live in the untrimmed sheet's coordinate space, just like links.
    func highlightText(page: Int, area: CGRect, frames: [PageFrame]) {
        guard let index = frames.firstIndex(where: { $0.shows(page: page, x: area.midX, y: area.midY) }) else { return }
        let frame = frames[index]
        let center = position(x: area.midX, y: area.midY, slot: index, frame: frame)
        let slot = slots[index].frame
        let size = CGSize(width: slot.width * area.width / frame.region.width,
                          height: slot.height * area.height / frame.region.height)
        let marker = UIView(frame: CGRect(origin: .zero, size: size).insetBy(dx: -5, dy: -5))
        marker.center = center
        marker.isUserInteractionEnabled = false
        marker.layer.cornerRadius = 4
        marker.layer.borderWidth = 2.5
        let yellow = UIColor.systemYellow.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        marker.layer.borderColor = yellow.cgColor
        marker.backgroundColor = yellow.withAlphaComponent(0.2)
        host.addSubview(marker)
        let rotation = CGAffineTransform(rotationAngle: frame.angle * .pi / 180)
        marker.transform = rotation
        scrollRectToVisible(marker.convert(marker.bounds.insetBy(dx: -20, dy: -20), to: self), animated: true)
        marker.transform = rotation.scaledBy(x: 0.8, y: 0.8)
        marker.alpha = 0
        UIView.animate(withDuration: 0.4, delay: 0.14, usingSpringWithDamping: 0.74,
                       initialSpringVelocity: 0, options: .allowUserInteraction) {
            marker.transform = rotation
            marker.alpha = 1
        } completion: { _ in
            UIView.animate(withDuration: 4, delay: 4.4, options: [.allowUserInteraction, .curveEaseIn]) {
                marker.alpha = 0
            } completion: { _ in
                Task { @MainActor in marker.removeFromSuperview() }
            }
        }
    }

    /// Fades an orange dot over a link's destination, scrolling it to mid-screen when the page is taller than the view.
    func flashArrival(on index: Int, x: Double, y: Double, frame: PageFrame) {
        let centre = position(x: x, y: y, slot: index, frame: frame)
        let diameter = markerSize.diameter(forPageWidth: slots[index].frame.width)
        let flash = PageMarker.arrival(diameter: diameter)
        flash.center = centre
        guard clipToPage(flash, on: index) else { return }
        var offset = geometry.offset
        if geometry.scrollsVertically {
            let limit = max(0, geometry.content.height - bounds.height)
            offset.y = min(limit, max(0, centre.y - bounds.height / 2))
        }
        if isZoomed {
            resetZoom(at: offset)
        } else if geometry.scrollsVertically {
            panTo(offset)
        }
        host.addSubview(flash)
        flash.alpha = 0
        let pulse = CABasicAnimation(keyPath: "opacity")
        // Pin the full-strength dot to the paper while it returns to reading scale.
        pulse.beginTime = flash.layer.convertTime(CACurrentMediaTime(), from: nil) + 0.22
        pulse.fillMode = .backwards
        pulse.fromValue = 1
        pulse.toValue = 0
        pulse.duration = 0.5
        pulse.repeatCount = 2
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            Task { @MainActor in flash.removeFromSuperview() }
        }
        flash.layer.add(pulse, forKey: "arrival")
        CATransaction.commit()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { host }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onScrollSettled?(self) }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        isResettingZoom = false
        onZoomSettled?(self)
    }
}

final class EditingClip: UIView {
    private let blocked = UIControl()

    func setHiddenLayer(_ hidden: Bool, warn: @escaping () -> Void) {
        if blocked.superview == nil {
            blocked.frame = bounds
            blocked.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            blocked.addAction(UIAction { _ in warn() }, for: .touchDown)
            addSubview(blocked)
        }
        blocked.isHidden = !hidden
    }
}

private extension PageLink {
    var markerTitle: String { "Link to page \(toPage + 1)" }
}

private extension PageButton {
    var markerTitle: String { label.isEmpty ? action.title : label }
}

struct MarkerActions {
    var follow: (PageLink) -> Void
    var deleteLink: (PageLink) -> Void
    var press: (PageButton) -> Void
    var editButton: (PageButton) -> Void
    var erase: (ReaderStorage.Marker) -> Void
    var move: (ReaderStorage.Marker, CGPoint) -> Bool
}

final class PageMarker: UIButton {
    // CALayer masks affect drawing only. Match the hit target to the visible part.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event), layer.mask?.frame.contains(point) != false else { return false }
        return (stageErase == nil && onMove == nil) || hypot(point.x - bounds.midX, point.y - bounds.midY) <= bounds.width / 2
    }

    static func arrival(diameter: CGFloat) -> PageMarker {
        let marker = PageMarker(diameter: diameter)
        marker.backgroundColor = UIColor(red: 1, green: 0.57, blue: 0, alpha: 0.3)
        marker.isUserInteractionEnabled = false
        marker.isAccessibilityElement = false
        return marker
    }

    private var removeLink: (() -> Void)?
    var isLink: Bool { removeLink != nil }
    private lazy var linkMenu = UIEditMenuInteraction(delegate: self)

    static func link(_ link: PageLink, diameter: CGFloat, actions: MarkerActions, contextualMenus: Bool) -> PageMarker {
        let marker = PageMarker(diameter: diameter)
        marker.backgroundColor = UIColor(red: 0, green: 0.5, blue: 1, alpha: 0.3)
        marker.accessibilityLabel = link.markerTitle
        marker.addAction(UIAction { [weak marker] _ in
            guard let marker, marker.window != nil, marker.isUserInteractionEnabled else { return }
            let feedback = CABasicAnimation(keyPath: "backgroundColor")
            feedback.fromValue = UIColor.black.withAlphaComponent(0.3).cgColor
            feedback.toValue = marker.backgroundColor?.cgColor
            feedback.duration = 0.2
            feedback.timingFunction = CAMediaTimingFunction(name: .easeIn)
            marker.layer.add(feedback, forKey: "follow")
            actions.follow(link)
        }, for: .touchUpInside)
        marker.removeLink = { actions.deleteLink(link) }
        // UIButton.menu also consumes a finger hold, which belongs to the reader.
        if contextualMenus {
            marker.addInteraction(marker.linkMenu)
            let click = UITapGestureRecognizer(target: marker, action: #selector(PageMarker.secondaryClick(_:)))
            click.buttonMaskRequired = .secondary
            click.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            marker.addGestureRecognizer(click)
        }
        return marker
    }

    private var stageErase: (() -> Void)?

    /// A separate control keeps playback, link navigation and settings gestures
    /// out of annotation mode, even during a pinch or a tool change.
    static func editing(_ title: String, erasing: Bool, erase: @escaping () -> Void) -> PageMarker {
        let dot = PageMarker(diameter: 36)
        dot.isUserInteractionEnabled = erasing
        dot.isAccessibilityElement = erasing
        if erasing {
            dot.backgroundColor = .red
            dot.layer.borderWidth = 3
            dot.layer.borderColor = UIColor(red: 0.6, green: 0, blue: 0, alpha: 1).cgColor
            let minus = CALayer()
            minus.frame = dot.bounds.insetBy(dx: 6, dy: 15)
            minus.backgroundColor = UIColor.white.cgColor
            dot.layer.addSublayer(minus)
            dot.accessibilityLabel = "Remove " + title
            dot.stageErase = erase
            dot.addGestureRecognizer(UITapGestureRecognizer(target: dot, action: #selector(PageMarker.eraseTapped)))
        } else {
            dot.backgroundColor = UIColor.white.withAlphaComponent(0.8)
            dot.layer.borderWidth = 2
            dot.layer.borderColor = UIColor(red: 0, green: 0.3, blue: 0.6, alpha: 0.5).cgColor
        }
        return dot
    }

    private var onMove: ((UIPanGestureRecognizer, CGPoint) -> Void)?
    private var dragOrigin = CGPoint.zero

    func enableMove(_ move: @escaping (UIPanGestureRecognizer, CGPoint) -> Void) {
        onMove = move
        isUserInteractionEnabled = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(moveMarker(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
    }

    @objc private func moveMarker(_ drag: UIPanGestureRecognizer) {
        if drag.state == .began { dragOrigin = center }
        onMove?(drag, dragOrigin)
    }

    @objc private func eraseTapped() {
        guard window != nil, !isHidden, isUserInteractionEnabled else { return }
        stageErase?()
    }

    override func accessibilityActivate() -> Bool {
        guard stageErase != nil else { return super.accessibilityActivate() }
        eraseTapped()
        return true
    }

    @objc private func secondaryClick(_ click: UITapGestureRecognizer) {
        linkMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: click.location(in: self)))
    }

    static func button(_ button: PageButton, diameter: CGFloat, actions: MarkerActions) -> PageMarker {
        let marker = PageMarker(diameter: diameter)
        let colour = button.action.category.colour
        marker.backgroundColor = colour.withAlphaComponent(0.3)
        if !button.label.isEmpty {
            // The stored appearance flag changes the label, leaving the circle filled.
            let atTop = button.isRing
            let label = UILabel()
            label.text = button.label
            label.textAlignment = .center
            label.font = .systemFont(ofSize: diameter * (atTop ? 0.14 : 0.24), weight: .bold)
            label.adjustsFontSizeToFitWidth = true
            label.textColor = atTop ? UIColor(white: 0.27, alpha: 1) : colour
            if atTop {
                label.shadowColor = UIColor.white.withAlphaComponent(0.7)
                label.shadowOffset = CGSize(width: 0, height: 1)
            }
            let width = diameter * (atTop ? 0.55 : 0.9)
            label.bounds.size = CGSize(width: width, height: ceil(label.font.lineHeight))
            label.center = CGPoint(x: diameter / 2, y: diameter * (atTop ? 0.12 : 0.5))
            label.isAccessibilityElement = false
            marker.addSubview(label)
        }
        marker.accessibilityLabel = button.markerTitle
        marker.addAction(UIAction { _ in actions.press(button) }, for: .touchUpInside)
        marker.onHold = { actions.editButton(button) }
        let hold = UILongPressGestureRecognizer(target: marker, action: #selector(PageMarker.handleHold(_:)))
        // A completed hold must never also activate the button when the finger lifts.
        hold.cancelsTouchesInView = true
        marker.addGestureRecognizer(hold)
        return marker
    }

    private var onHold: (() -> Void)?

    @objc private func handleHold(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        onHold?()
    }

    private init(diameter: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        layer.cornerRadius = diameter / 2
        layer.borderWidth = 1
        layer.borderColor = UIColor.black.withAlphaComponent(0.3).cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

extension PageMarker: @preconcurrency UIEditMenuInteractionDelegate {
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard isLink, isUserInteractionEnabled else { return nil }
        let confirm = UIMenu(title: "Delete\u{2026}", image: UIImage(systemName: "trash"), options: .destructive, children: [
            UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self, window != nil, !isHidden, isUserInteractionEnabled else { return }
                removeLink?()
            },
            UIAction(title: "Cancel", image: UIImage(systemName: "trash.slash")) { _ in }
        ])
        return UIMenu(children: [confirm])
    }
}

extension ButtonAction.Category {
    var colour: UIColor {
        switch self {
        case .metronome: .red
        case .tempo: UIColor(red: 1, green: 0.40, blue: 0, alpha: 1)
        case .seekAudio: UIColor(red: 1, green: 0.81, blue: 0, alpha: 1)
        case .playAudio: UIColor(red: 0.81, green: 1, blue: 0, alpha: 1)
        case .pitch: UIColor(red: 0.21, green: 0.83, blue: 0, alpha: 1)
        case .midi: UIColor(red: 0, green: 0.26, blue: 1, alpha: 1)
        case .note: UIColor(red: 0.37, green: 0, blue: 1, alpha: 1)
        case .navigation: UIColor(red: 0.86, green: 0, blue: 0.87, alpha: 1)
        case .link: .gray
        }
    }
}

private final class GutterShadow: UIView {
    static let halfWidth: CGFloat = 7

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let gradient = CAGradientLayer()
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        let ink = UIColor.black
        gradient.colors = [ink.withAlphaComponent(0), ink.withAlphaComponent(0.045), ink.withAlphaComponent(0)].map(\.cgColor)
        gradient.locations = [0, 0.5, 1]
        layer.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private final class HalfPageDivider: UIView {
    private static let lineHeight = HalfTurnGuide.thickness
    private static let shadowHeight: CGFloat = 26
    private static let tabSize = CGSize(width: 31.5, height: HalfTurnGuide.tabHeight)
    private static let blue = UIColor(displayP3Red: 51 / 255, green: 118 / 255, blue: 161 / 255, alpha: 1)

    static func indicator() -> CAShapeLayer {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 9, y: 2))
        path.addLine(to: CGPoint(x: 2, y: 9))
        path.addLine(to: CGPoint(x: 9, y: 16))
        path.move(to: CGPoint(x: 2, y: 9))
        path.addLine(to: CGPoint(x: 20, y: 9))
        let arrow = CAShapeLayer()
        arrow.bounds = CGRect(x: 0, y: 0, width: 22, height: 18)
        arrow.path = path.cgPath
        arrow.lineWidth = 3
        arrow.lineCap = .round
        arrow.lineJoin = .round
        arrow.fillColor = nil
        arrow.strokeColor = blue.withAlphaComponent(0.5).cgColor
        arrow.actions = ["position": NSNull(), "hidden": NSNull()]
        return arrow
    }

    func move(to y: CGFloat) {
        frame.origin.y = y - Self.lineHeight / 2 - Self.shadowHeight
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        point.x >= bounds.maxX - Self.tabSize.width && point.y >= Self.shadowHeight && bounds.contains(point)
    }

    init(width: CGFloat, y: CGFloat) {
        let top = y - Self.lineHeight / 2
        super.init(frame: CGRect(x: 0, y: top - Self.shadowHeight, width: width, height: Self.shadowHeight + Self.tabSize.height))
        let shadow = CAGradientLayer()
        shadow.frame = CGRect(x: 0, y: 0, width: width, height: Self.shadowHeight)
        shadow.colors = [0, 0.005, 0.026, 0.058, 0.085, 0.15].map { UIColor.black.withAlphaComponent($0).cgColor }
        shadow.locations = [0, 0.25, 0.5, 0.75, 0.865, 1]
        layer.addSublayer(shadow)
        let line = UIView(frame: CGRect(x: 0, y: Self.shadowHeight, width: width, height: Self.lineHeight))
        line.backgroundColor = Self.blue
        addSubview(line)
        let tab = UIView(frame: CGRect(x: width - Self.tabSize.width, y: Self.shadowHeight, width: Self.tabSize.width, height: Self.tabSize.height))
        // Round the inside corner where the handle meets the rule as well as the outer edge.
        let radius: CGFloat = 2.5
        let bottom = tab.bounds.height
        let path = UIBezierPath()
        path.move(to: CGPoint(x: tab.bounds.width, y: Self.lineHeight))
        path.addLine(to: CGPoint(x: -radius, y: Self.lineHeight))
        path.addArc(withCenter: CGPoint(x: -radius, y: Self.lineHeight + radius), radius: radius,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addArc(withCenter: CGPoint(x: radius, y: bottom - radius), radius: radius,
                    startAngle: .pi, endAngle: .pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: tab.bounds.width, y: bottom))
        path.close()
        let grip = CAShapeLayer()
        grip.fillColor = Self.blue.cgColor
        grip.path = path.cgPath
        tab.layer.addSublayer(grip)
        addSubview(tab)
        for row in 0..<3 {
            let bar = UIView(frame: CGRect(x: 5, y: 6 + CGFloat(row) * 3.5, width: 22, height: 1.5))
            bar.backgroundColor = .white
            tab.addSubview(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
