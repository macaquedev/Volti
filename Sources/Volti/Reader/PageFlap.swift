import UIKit

/// What a page canvas shows, captured on the main thread so the curl's flap image can be
/// composed anywhere. Equal inputs compose identical images.
struct FlapInputs: Equatable, @unchecked Sendable {
    struct Layer: Equatable {
        var frame: CGRect
        var fill: CGColor?
        var image: CGImage?

        static func == (lhs: Layer, rhs: Layer) -> Bool {
            lhs.frame == rhs.frame && lhs.image === rhs.image && lhs.fill == rhs.fill
        }
    }

    var size: CGSize
    var scale: CGFloat
    var backdrop: CGColor
    var layers: [Layer]

    /// Nil when the canvas shows something the flap cannot reproduce: zoom, a page still
    /// rendering, or extra views such as the live annotation editor.
    @MainActor
    init?(canvas: PageCanvas, scale: CGFloat, backdrop: UIColor) {
        guard !canvas.isZoomed, canvas.slots.allSatisfy({ $0.image?.cgImage != nil }) else { return nil }
        let views = canvas.slots + canvas.annotationSlots + canvas.highlightSlots
        guard let content = canvas.slots.first?.superview,
              content.subviews.allSatisfy({ view in views.contains { $0 === view } }) else { return nil }
        let offset = canvas.contentOffset
        let visible = CGRect(origin: .zero, size: canvas.bounds.size)
        size = canvas.bounds.size
        self.scale = scale
        self.backdrop = backdrop.cgColor
        layers = content.subviews.compactMap { view -> Layer? in
            guard let view = view as? UIImageView, !view.isHidden else { return nil }
            let frame = view.frame.offsetBy(dx: -offset.x, dy: -offset.y)
            guard frame.intersects(visible) else { return nil }
            return Layer(frame: frame, fill: view.backgroundColor?.cgColor, image: view.image?.cgImage)
        }
    }

    /// Draws into a context in the page bitmap's own format, so each draw is a copy rather than
    /// a per-pixel colour conversion, and draws only the visible part of each image.
    func compose() -> CGImage? {
        guard let reference = layers.lazy.compactMap(\.image).first, let space = reference.colorSpace else { return nil }
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.setFillColor(backdrop)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        let visible = CGRect(origin: .zero, size: size)
        for layer in layers {
            let shown = layer.frame.intersection(visible)
            if let fill = layer.fill {
                context.setFillColor(fill)
                context.fill(shown)
            }
            guard let image = layer.image else { continue }
            let pixelsPerPoint = CGFloat(image.width) / layer.frame.width
            let crop = CGRect(
                x: (shown.minX - layer.frame.minX) * pixelsPerPoint, y: (shown.minY - layer.frame.minY) * pixelsPerPoint,
                width: shown.width * pixelsPerPoint, height: shown.height * pixelsPerPoint
            ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let part = image.cropping(to: crop) else { continue }
            context.interpolationQuality = abs(pixelsPerPoint - scale) < 0.01 ? .none : .medium
            context.saveGState()
            context.translateBy(x: shown.minX, y: shown.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(part, in: CGRect(origin: .zero, size: shown.size))
            context.restoreGState()
        }
        return context.makeImage()
    }
}
