import UIKit

final class PageScrollView: UIScrollView {
    let imageView = UIImageView()
    let aspect: CGFloat
    let fitsWholePage: Bool

    init(frame: CGRect, aspect: CGFloat, fitsWholePage: Bool) {
        self.aspect = aspect
        self.fitsWholePage = fitsWholePage
        super.init(frame: frame)
        backgroundColor = Theme.page.paperUIColor
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = false
        imageView.contentMode = .scaleToFill
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var pageSize: CGSize {
        PageScrollView.pageSize(aspect: aspect, in: bounds.size, fitsWholePage: fitsWholePage)
    }

    static func pageSize(aspect: CGFloat, in container: CGSize, fitsWholePage: Bool) -> CGSize {
        let width = fitsWholePage ? min(container.width, container.height * aspect) : container.width
        return CGSize(width: width, height: width / aspect)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = pageSize
        contentSize = CGSize(width: bounds.width, height: max(size.height, bounds.height))
        imageView.frame = CGRect(
            x: (bounds.width - size.width) / 2,
            y: fitsWholePage ? (bounds.height - size.height) / 2 : 0,
            width: size.width, height: size.height)
    }

    var maxOffsetY: CGFloat { max(0, contentSize.height - bounds.height) }
    var isAtTop: Bool { contentOffset.y <= 1 }
    var isAtBottom: Bool { contentOffset.y >= maxOffsetY - 1 }

    func scrollToTop(animated: Bool) { setContentOffset(.zero, animated: animated) }
    func scrollToBottom(animated: Bool) { setContentOffset(CGPoint(x: 0, y: maxOffsetY), animated: animated) }
}
