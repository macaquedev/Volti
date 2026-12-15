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
        if geometry.frames.count == 2 { host.addSubview(GutterShadow(frame: gutterFrame)) }
        updateScrollability()
    }

    private var gutterFrame: CGRect {
        let spine = geometry.frames[1].minX
        let top = SpreadLayout.landscapeScrollTopPad
        return CGRect(x: spine - GutterShadow.halfWidth, y: top, width: 2 * GutterShadow.halfWidth,
                      height: geometry.content.height - top - SpreadLayout.landscapeScrollBottomPad)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var isZoomed: Bool { zoomScale > 1.01 }
    var maxOffsetY: CGFloat { max(0, contentSize.height - bounds.height) }
    var isAtTop: Bool { contentOffset.y <= 1 }
    var isAtBottom: Bool { contentOffset.y >= maxOffsetY - 1 }

    func scrollToTop(animated: Bool) { setContentOffset(.zero, animated: animated) }
    func scrollToBottom(animated: Bool) { setContentOffset(CGPoint(x: 0, y: maxOffsetY), animated: animated) }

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

    func setLinks(_ links: [PageLink], crops: [CGRect], follow: @escaping (PageLink) -> Void) {
        host.subviews.compactMap { $0 as? LinkDot }.forEach { $0.removeFromSuperview() }
        for (index, page) in pages.enumerated() {
            let slot = slots[index], crop = crops[index]
            for link in links where link.fromPage == page {
                let dot = LinkDot(link: link, follow: follow)
                dot.center = CGPoint(x: slot.frame.minX + slot.frame.width * (link.fromX - crop.minX) / crop.width,
                                     y: slot.frame.minY + slot.frame.height * (link.fromY - crop.minY) / crop.height)
                host.addSubview(dot)
            }
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { host }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { updateScrollability() }

    private func updateScrollability() {
        let pansAtRest = geometry.scrollsVertically || geometry.content.width > bounds.width + 1
        isScrollEnabled = pansAtRest || isZoomed
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onScrollSettled?(self) }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { onScrollSettled?(self) }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        onZoomSettled?(self)
    }
}

final class EditingClip: UIView {}

final class LinkDot: UIButton {
    static let diameter: CGFloat = 26

    init(link: PageLink, follow: @escaping (PageLink) -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter))
        backgroundColor = UIColor.systemBlue.withAlphaComponent(0.8)
        layer.cornerRadius = Self.diameter / 2
        layer.borderWidth = 2
        layer.borderColor = UIColor.white.cgColor
        accessibilityLabel = "Link to page \(link.toPage + 1)"
        addAction(UIAction { _ in follow(link) }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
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
