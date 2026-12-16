import PencilKit
import UIKit

/// PDF selections don't lift the page itself. Only the clipboard gets a flattened
/// patch, and a cut paints white into the current layer's undoable image.
@MainActor
struct LassoPDFClip {
    let pageImage: UIImage
    let bounds: CGRect
    let outline: CGPath

    private var toView: CGAffineTransform { AnnotationRenderer.pageToView(bounds.size) }

    func capture(image: CGImage?, drawing: PKDrawing, marks: [AnnotationMark]) -> LiftedSelection? {
        guard let page = pageImage.cgImage, bounds.width > 0 else { return nil }
        let scale = CGFloat(page.width) / bounds.width
        var toPixels = CGAffineTransform(scaleX: scale, y: scale)
        guard let path = outline.copy(using: &toPixels),
              let rect = RasterImage.pixelRect(path.boundingBoxOfPath, in: page),
              let context = RasterImage.context(width: Int(rect.width), height: Int(rect.height))
        else { return nil }

        context.translateBy(x: -rect.minX, y: -rect.minY)
        context.addPath(path)
        context.clip()
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        let region = rect.applying(toPixels.inverted())
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            UIColor.white.setFill()
            context.fill(region)
            pageImage.draw(in: bounds)
            if let image {
                context.drawUpright(image, in: AnnotationRenderer.imageRect(image, width: bounds.width))
            }
            if !drawing.strokes.isEmpty {
                drawing.image(from: region, scale: scale).draw(in: region)
            }
            for mark in marks { AnnotationRenderer.draw(mark, transform: toView) }
        }
        guard let pixels = context.makeImage() else { return nil }
        return LiftedSelection(
            pageWidth: bounds.width, outline: outline, originalDrawing: PKDrawing(), strokes: [],
            pixels: pixels, pixelOutline: path, pixelRect: rect, pixelsPerPoint: scale, isCopy: true)
    }

    /// Subtract just the cut shape from crossing strokes, preserving any earlier
    /// partial erasures. PencilKit stores masks in the stroke's local coordinates.
    func cutting(_ drawing: PKDrawing) -> PKDrawing? {
        var changed = false
        let clipped = drawing.strokes.compactMap { stroke -> PKStroke? in
            guard outline.boundingBoxOfPath.intersects(stroke.renderBounds) else { return stroke }
            var inverse = stroke.transform.inverted()
            guard let local = outline.copy(using: &inverse) else { return stroke }
            let area = CGPath(rect: stroke.renderBounds.applying(inverse), transform: nil)
            guard !area.intersection(local).isEmpty else { return stroke }
            let visible = stroke.mask.map { $0.cgPath.normalized(using: $0.usesEvenOddFillRule ? .evenOdd : .winding) } ?? area
            let remainder = visible.subtracting(local)
            changed = true
            guard !remainder.isEmpty else { return nil }
            var result = stroke
            result.mask = UIBezierPath(cgPath: remainder)
            return result
        }
        return changed ? PKDrawing(strokes: clipped) : nil
    }

    func cover(image: CGImage?, model: AnnotationModel, layerID: Int64, page: Int) -> CGImage? {
        guard let width = image?.width ?? pageImage.cgImage?.width, bounds.width > 0 else { return nil }
        let scale = CGFloat(width) / bounds.width
        let toPixels = CGAffineTransform(scaleX: scale, y: scale)
        var region = outline.boundingBoxOfPath
        // Text and stamps have no editable clipping mask. Preserve fragments
        // outside the cut as pixels, leaving unrelated marks editable.
        let affected = model.marks(layerID: layerID, page: page).filter { mark in
            let rect = AnnotationRenderer.markBounds(mark).applying(toView)
            guard !outline.intersection(CGPath(rect: rect, transform: nil)).isEmpty else { return false }
            region = region.union(rect)
            return true
        }
        let edited = model.editImage(layerID: layerID, page: page, region: region.applying(toPixels),
                                     creatingIfMissing: bounds.size.applying(toPixels)) { context in
            context.concatenate(toPixels)
            UIGraphicsPushContext(context)
            defer { UIGraphicsPopContext() }
            for mark in affected { AnnotationRenderer.draw(mark, transform: toView) }
            context.setFillColor(UIColor.white.cgColor)
            context.addPath(outline)
            context.fillPath()
        }
        guard let edited else { return nil }
        for mark in affected { model.deleteMark(mark) }
        return edited
    }
}
