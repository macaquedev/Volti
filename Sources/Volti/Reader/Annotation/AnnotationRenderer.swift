import PencilKit
import UIKit

struct LayerContent {
    var image: CGImage?
    var drawing: PKDrawing?
    var marks: [AnnotationMark]

    var isEmpty: Bool { image == nil && (drawing?.strokes.isEmpty ?? true) && marks.isEmpty }
}

@MainActor
enum AnnotationRenderer {
    static func pageToView(_ size: CGSize) -> CGAffineTransform {
        let scale = size.width / AnnotationSpace.width
        return CGAffineTransform(scaleX: scale, y: scale)
    }

    static func image(of contents: [LayerContent], size: CGSize, scale: CGFloat, background: UIColor? = nil) -> UIImage? {
        let hasContent = contents.contains { !$0.isEmpty }
        guard size.width > 0, size.height > 0, hasContent || background != nil else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let transform = pageToView(size)
        var result: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            result = UIGraphicsImageRenderer(size: size, format: format).image { context in
                if let background {
                    background.setFill()
                    context.fill(CGRect(origin: .zero, size: size))
                }
                for content in contents {
                    if let image = content.image {
                        UIImage(cgImage: image).draw(in: imageRect(image, width: size.width))
                    }
                    if let drawing = content.drawing, !drawing.strokes.isEmpty {
                        drawing.transformed(using: transform)
                            .image(from: CGRect(origin: .zero, size: size), scale: scale)
                            .draw(in: CGRect(origin: .zero, size: size))
                    }
                    for mark in content.marks { draw(mark, transform: transform) }
                }
            }
        }
        return result
    }

    /// Raster layers span the page rect, so the image's aspect is the page's.
    static func imageRect(_ image: CGImage, width: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: width, height: width * CGFloat(image.height) / CGFloat(max(1, image.width)))
    }

    static func draw(_ mark: AnnotationMark, transform: CGAffineTransform) {
        let centre = CGPoint(x: mark.x, y: mark.y).applying(transform)
        let size = mark.size * transform.a
        let colour = RGBA(hex: mark.colour).uiColor
        switch mark.kind {
        case .text:
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: colour,
            ]
            let text = NSAttributedString(string: mark.content, attributes: attributes)
            let bounds = text.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin], context: nil)
            text.draw(at: CGPoint(x: centre.x - bounds.width / 2, y: centre.y - bounds.height / 2))
        case .stamp:
            drawStamp(StampKind(rawValue: mark.content) ?? .halfNote, centre: centre, height: size, colour: colour)
        }
    }

    static func drawStamp(_ stamp: StampKind, centre: CGPoint, height: CGFloat, colour: UIColor) {
        if stamp == .halfNote {
            let rect = CGRect(x: centre.x - height * 0.34, y: centre.y - height / 2, width: height * 0.68, height: height)
            let path = UIBezierPath(cgPath: HalfNoteShape().path(in: rect).cgPath)
            path.lineWidth = max(1, height * 0.07)
            path.lineCapStyle = .round
            colour.setStroke()
            path.stroke()
        } else if let glyph = stamp.glyph {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: height), .foregroundColor: colour,
            ]
            let text = NSAttributedString(string: glyph, attributes: attributes)
            let bounds = text.size()
            text.draw(at: CGPoint(x: centre.x - bounds.width / 2, y: centre.y - bounds.height / 2))
        } else if let name = stamp.symbolName,
                  let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: height * 0.8))?
                    .withTintColor(colour, renderingMode: .alwaysOriginal) {
            image.draw(at: CGPoint(x: centre.x - image.size.width / 2, y: centre.y - image.size.height / 2))
        }
    }

    static func markBounds(_ mark: AnnotationMark) -> CGRect {
        let width: CGFloat
        switch mark.kind {
        case .text:
            let font = UIFont.systemFont(ofSize: mark.size, weight: .medium)
            width = (mark.content as NSString).size(withAttributes: [.font: font]).width
        case .stamp:
            width = mark.size
        }
        return CGRect(x: mark.x - width / 2 - 8, y: mark.y - mark.size / 2 - 8, width: width + 16, height: mark.size + 16)
    }
}
