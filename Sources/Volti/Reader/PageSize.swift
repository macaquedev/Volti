import Foundation

extension CGSize {
    func fittingPage(aspect: CGFloat) -> CGSize {
        guard aspect.isFinite, aspect > 0, width > 0, height > 0 else { return .zero }
        let fittedWidth = min(width, height * aspect)
        return CGSize(width: fittedWidth, height: fittedWidth / aspect)
    }
}
