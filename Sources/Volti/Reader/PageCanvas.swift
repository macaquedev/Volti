import Metal
import UIKit

@MainActor
final class PageCanvas: UIScrollView, UIScrollViewDelegate {
    static let maximumZoom: CGFloat = 5

    let geometry: SpreadGeometry
    let pages: [Int]
    private let host = UIView()
    private(set) var slots: [UIImageView] = []
    private(set) var annotationSlots: [UIImageView] = []
    private(set) var highlightSlots: [UIImageView] = []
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
            let highlight = UIImageView(frame: frame)
            highlight.contentMode = .scaleToFill
            highlight.isUserInteractionEnabled = false
            highlight.layer.compositingFilter = "multiplyBlendMode"
            host.addSubview(highlight)
            highlightSlots.append(highlight)
        }
        if let divider = geometry.divider {
            maskSlotsAroundDivider(divider)
            host.addSubview(HalfPageDivider(width: geometry.content.width, y: divider))
        } else if geometry.frames.count == 2 {
            host.addSubview(GutterShadow(frame: gutterFrame))
        }
    }

    /// The turned-in next page covers the top of the screen; the current page stays put below the divider.
    private func maskSlotsAroundDivider(_ divider: CGFloat) {
        for (index, frame) in geometry.frames.enumerated() {
            let visibleY = index == 0 ? divider : frame.minY
            let visibleHeight = index == 0 ? frame.maxY - divider : divider - frame.minY
            let visible = CGRect(x: 0, y: visibleY - frame.minY, width: frame.width, height: max(0, visibleHeight))
            for views in [slots, annotationSlots, highlightSlots] {
                let mask = CALayer()
                mask.backgroundColor = UIColor.black.cgColor
                mask.frame = visible
                views[index].layer.mask = mask
            }
        }
    }

    private var gutterFrame: CGRect {
        let spine = geometry.frames[1].minX
        let top = SpreadLayout.landscapeScrollTopPad
        return CGRect(x: spine - GutterShadow.halfWidth, y: top, width: 2 * GutterShadow.halfWidth,
                      height: geometry.content.height - top - SpreadLayout.landscapeScrollBottomPad)
    }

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

    func resetZoom() { setZoomScale(1, animated: true) }

    /// The overlay spans the whole page, clipped to the slot, so ink keeps whole-page coordinates.
    func addEditingOverlay(_ overlay: UIView, onSlot index: Int) {
        guard slots.indices.contains(index) else { return }
        let clip = EditingClip(frame: slots[index].frame)
        clip.clipsToBounds = true
        clip.addSubview(overlay)
        host.addSubview(clip)
    }

    /// Where the whole page lies inside its slot when the slot shows only `crop`.
    func wholePageFrame(onSlot index: Int, crop: CGRect) -> CGRect {
        let slot = slots[index].bounds
        let whole = CGSize(width: slot.width / crop.width, height: slot.height / crop.height)
        return CGRect(origin: CGPoint(x: -crop.minX * whole.width, y: -crop.minY * whole.height), size: whole)
    }

    var isEditingAnnotations = false {
        didSet { panGestureRecognizer.minimumNumberOfTouches = isEditingAnnotations ? 2 : 1 }
    }

    private var largeMarkers = false

    func setMarkers(links: [PageLink], buttons: [PageButton], frames: [PageFrame], actions: MarkerActions,
                    large: Bool, contextualMenus: Bool) {
        largeMarkers = large
        host.subviews.compactMap { $0 as? PageMarker }.forEach { $0.removeFromSuperview() }
        for index in pages.indices {
            let diameter = PageMarker.diameter(forPageWidth: slots[index].frame.width, large: largeMarkers)
            let frame = frames[index]
            for link in links where frame.shows(page: link.fromPage, x: link.fromX, y: link.fromY) {
                let dot = PageMarker.link(link, diameter: diameter, actions: actions)
                dot.center = position(x: link.fromX, y: link.fromY, slot: index, frame: frame)
                if !contextualMenus { dot.menu = nil }
                host.addSubview(dot)
            }
            for button in buttons where frame.shows(page: button.page, x: button.x, y: button.y) {
                let dot = PageMarker.button(button, diameter: diameter, actions: actions)
                dot.center = position(x: button.x, y: button.y, slot: index, frame: frame)
                if !contextualMenus { dot.menu = nil }
                host.addSubview(dot)
            }
        }
    }

    private func position(x: Double, y: Double, slot index: Int, frame: PageFrame) -> CGPoint {
        let slot = slots[index]
        let point = frame.viewPoint(x: x, y: y)
        return CGPoint(x: slot.frame.minX + slot.frame.width * point.x, y: slot.frame.minY + slot.frame.height * point.y)
    }

    /// Fades an orange dot over a link's destination, scrolling it to mid-screen when the page is taller than the view.
    func flashArrival(page: Int, x: Double, y: Double, frames: [PageFrame]) {
        guard let index = pages.firstIndex(of: page) else { return }
        let centre = position(x: x, y: y, slot: index, frame: frames[index])
        let diameter = PageMarker.diameter(forPageWidth: slots[index].frame.width, large: largeMarkers)
        if maxOffsetY > 0 {
            let scaled = centre.y * zoomScale
            panTo(CGPoint(x: contentOffset.x, y: scaled - bounds.height / 2))
        }
        let flash = UIView(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        flash.center = centre
        flash.isUserInteractionEnabled = false
        flash.layer.cornerRadius = diameter / 2
        flash.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.55)
        host.addSubview(flash)
        UIView.animateKeyframes(withDuration: 1.4, delay: 0, options: []) {
            UIView.addKeyframe(withRelativeStartTime: 0.1, relativeDuration: 0.25) { flash.alpha = 0 }
            UIView.addKeyframe(withRelativeStartTime: 0.35, relativeDuration: 0.2) { flash.alpha = 1 }
            UIView.addKeyframe(withRelativeStartTime: 0.65, relativeDuration: 0.35) { flash.alpha = 0 }
        } completion: { _ in
            Task { @MainActor in flash.removeFromSuperview() }
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { host }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onScrollSettled?(self) }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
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

struct MarkerActions {
    var follow: (PageLink) -> Void
    var deleteLink: (PageLink) -> Void
    var press: (PageButton) -> Void
    var deleteButton: (PageButton) -> Void
}

final class PageMarker: UIButton {
    static func diameter(forPageWidth width: CGFloat, large: Bool = false) -> CGFloat {
        min(88, max(34, width * 0.07)) * (large ? 1.5 : 1)
    }

    static func link(_ link: PageLink, diameter: CGFloat, actions: MarkerActions) -> PageMarker {
        let marker = PageMarker(diameter: diameter)
        marker.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.4)
        marker.layer.borderWidth = 1
        marker.layer.borderColor = UIColor.systemBlue.withAlphaComponent(0.6).cgColor
        marker.accessibilityLabel = "Link to page \(link.toPage + 1)"
        marker.addAction(UIAction { _ in actions.follow(link) }, for: .touchUpInside)
        marker.attachDeleteMenu { actions.deleteLink(link) }
        return marker
    }

    static func button(_ button: PageButton, diameter: CGFloat, actions: MarkerActions) -> PageMarker {
        let marker = PageMarker(diameter: diameter)
        let colour = button.action.category.colour
        if button.isRing {
            marker.layer.borderWidth = 3
            marker.layer.borderColor = colour.withAlphaComponent(0.8).cgColor
        } else {
            marker.backgroundColor = colour.withAlphaComponent(0.45)
        }
        marker.setTitle(button.label, for: .normal)
        marker.setTitleColor(.label, for: .normal)
        marker.titleLabel?.font = .systemFont(ofSize: diameter * 0.4, weight: .semibold)
        marker.titleLabel?.adjustsFontSizeToFitWidth = true
        marker.accessibilityLabel = button.label.isEmpty ? button.action.title : button.label
        marker.addAction(UIAction { _ in actions.press(button) }, for: .touchUpInside)
        marker.attachDeleteMenu { actions.deleteButton(button) }
        return marker
    }

    private init(diameter: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        layer.cornerRadius = diameter / 2
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func attachDeleteMenu(_ delete: @escaping () -> Void) {
        let confirm = UIMenu(title: "Delete\u{2026}", image: UIImage(systemName: "trash"), options: .destructive, children: [
            UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in delete() },
            UIAction(title: "Cancel", image: UIImage(systemName: "trash.slash")) { _ in }
        ])
        menu = UIMenu(children: [confirm])
        showsMenuAsPrimaryAction = false
    }
}

extension ButtonAction.Category {
    var colour: UIColor {
        switch self {
        case .metronome: .systemRed
        case .tempo: .systemOrange
        case .pitch: .systemGreen
        case .navigation: .systemPurple
        case .link: .systemGray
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
    static let lineHeight: CGFloat = 8
    static let shadowHeight: CGFloat = 15
    static let tabSize = CGSize(width: 63, height: 40)
    static let blue = UIColor(red: 0, green: 0.62, blue: 0.796, alpha: 1)

    init(width: CGFloat, y: CGFloat) {
        let top = y - Self.lineHeight / 2
        super.init(frame: CGRect(x: 0, y: top - Self.shadowHeight, width: width, height: Self.shadowHeight + Self.tabSize.height))
        isUserInteractionEnabled = false
        let shadow = CAGradientLayer()
        shadow.frame = CGRect(x: 0, y: 0, width: width, height: Self.shadowHeight)
        shadow.colors = [UIColor.black.withAlphaComponent(0), UIColor.black.withAlphaComponent(0.14)].map(\.cgColor)
        layer.addSublayer(shadow)
        let line = UIView(frame: CGRect(x: 0, y: Self.shadowHeight, width: width, height: Self.lineHeight))
        line.backgroundColor = Self.blue
        addSubview(line)
        let tab = UIView(frame: CGRect(x: width - Self.tabSize.width, y: Self.shadowHeight, width: Self.tabSize.width, height: Self.tabSize.height))
        tab.backgroundColor = Self.blue
        tab.layer.cornerRadius = 12
        tab.layer.maskedCorners = [.layerMinXMaxYCorner]
        addSubview(tab)
        for row in 0..<3 {
            let bar = UIView(frame: CGRect(x: 15, y: 14 + CGFloat(row) * 7, width: 34, height: 3))
            bar.backgroundColor = .white
            tab.addSubview(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}
