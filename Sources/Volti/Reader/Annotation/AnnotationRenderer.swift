import PencilKit
import UIKit

struct LayerContent: Sendable {
    var image: CGImage?
    var drawing: PKDrawing?
    var marks: [AnnotationMark]

    var isEmpty: Bool { image == nil && (drawing?.strokes.isEmpty ?? true) && marks.isEmpty }
}

extension AnnotationStore {
    /// Decode only the visible page's attachments before returning to the UI.
    func visibleContent(scoreID: Int64, page: Int) async throws -> [LayerContent] {
        let snapshot = try await load(scoreID: scoreID, visiblePage: page)
        let marks = Dictionary(grouping: snapshot.marks, by: \.layerID)
        return try snapshot.layers.compactMap { layer in
            try Task.checkCancellation()
            guard let id = layer.id else { return nil }
            let key = DrawingKey(layerID: id, page: page)
            return LayerContent(
                image: snapshot.images[key].flatMap(RasterImage.decode),
                drawing: snapshot.drawings[key].flatMap { try? PKDrawing(data: $0) },
                marks: marks[id] ?? [])
        }
    }
}

/// Bounded to one reader. Each entry is a finished transparent sheet, never a
/// PDF page, editor snapshot or source for export.
@MainActor
final class ReaderOverlayCache {
    struct Key: Equatable {
        let frame: PageFrame
        let size: CGSize
        let scale: CGFloat
        let revision: Int
    }

    private var entries: [(key: Key, image: UIImage, cost: Int)] = []

    func removeAll() {
        entries.removeAll()
    }

    func image(for key: Key) -> UIImage? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let hit = entries.remove(at: index)
        entries.append(hit)
        return hit.image
    }

    func insert(_ image: UIImage, for key: Key) {
        guard let pixels = image.cgImage else { return }
        let cost = pixels.bytesPerRow * pixels.height
        // Two of these sheets normally also belong to the visible canvas and
        // Curl's prepared previous page. Keep one more without reducing the
        // native 64-bit colour range of translucent ink.
        let limit = 144 * 1024 * 1024
        guard cost <= limit else { return }
        entries.removeAll { $0.key.revision != key.revision }
        while entries.count >= 4 || entries.reduce(cost, { $0 + $1.cost }) > limit {
            entries.removeFirst()
        }
        entries.append((key, image, cost))
    }
}

@MainActor
enum AnnotationRenderer {
    static func pageToView(_ size: CGSize) -> CGAffineTransform {
        let scale = size.width / AnnotationSpace.width
        return CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Draws page content into `size`; `crop` is the fraction of the page those pixels show.
    static func image(
        of contents: [LayerContent], size: CGSize, scale: CGFloat, background: UIColor? = nil, crop: CGRect = PageCrop.full,
        angle: Double = 0
    ) -> UIImage? {
        let hasContent = contents.contains { !$0.isEmpty }
        guard size.width > 0, size.height > 0, hasContent || background != nil else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let paper = PageCrop.paper(in: CGRect(origin: .zero, size: size), showing: crop)
        let pageSize = paper.size
        let visible = CGRect(x: -paper.minX, y: -paper.minY, width: size.width, height: size.height)
        let transform = pageToView(pageSize)
        var result: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            result = UIGraphicsImageRenderer(size: size, format: format).image { context in
                context.cgContext.translateBy(x: -visible.minX, y: -visible.minY)
                if let background {
                    background.setFill()
                    context.fill(visible)
                }
                let page = CGRect(origin: .zero, size: pageSize)
                if angle != 0 {
                    context.cgContext.translateBy(x: page.midX, y: page.midY)
                    context.cgContext.rotate(by: angle * .pi / 180)
                    context.cgContext.translateBy(x: -page.midX, y: -page.midY)
                }
                // The clip in page coordinates bounds the visible ink after rotation.
                // Never ask PencilKit to rasterize the entire enlarged sheet.
                let drawn = angle == 0 ? visible : context.cgContext.boundingBoxOfClipPath.intersection(page)
                for content in contents {
                    if let image = content.image {
                        UIImage(cgImage: image).draw(in: imageRect(image, width: pageSize.width))
                    }
                    if let drawing = content.drawing, !drawing.strokes.isEmpty, !drawn.isEmpty {
                        drawing.transformed(using: transform)
                            .image(from: drawn, scale: scale)
                            .draw(in: drawn)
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
        if mark.orientation != nil {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(mark.localToPage.concatenating(transform))
            drawLocal(mark, transform: .identity)
        } else {
            drawLocal(mark, transform: transform)
        }
    }

    private static func drawLocal(_ mark: AnnotationMark, transform: CGAffineTransform) {
        switch mark.kind {
        case .text:
            AnnotationTextLayout(mark).draw(transform: transform)
        case .stamp:
            let centre = CGPoint(x: mark.x, y: mark.y).applying(transform)
            let size = mark.size * transform.a
            let colour = RGBA(hex: mark.colour).uiColor
            drawStamp(StampLibrary.stamp(id: mark.content), centre: centre, box: size, colour: colour, tinted: mark.tinted)
        }
    }

    static func drawStamp(_ stamp: Stamp, centre: CGPoint, box: CGFloat, colour: UIColor, tinted: Bool? = true) {
        let ink = tinted == false ? UIColor.black : colour
        switch stamp.artwork {
        case .music(let glyph):
            ink.setFill()
            UIBezierPath(cgPath: StampGeometry.path(for: glyph, centre: centre, box: box)).fill()
        case .symbol(let name):
            let configuration = UIImage.SymbolConfiguration(pointSize: box * 0.7)
            guard let image = UIImage(systemName: name, withConfiguration: configuration)?
                .withTintColor(ink, renderingMode: .alwaysOriginal) else { return }
            image.draw(at: CGPoint(x: centre.x - image.size.width / 2, y: centre.y - image.size.height / 2))
        case .image(let url):
            guard let image = UIImage(contentsOfFile: url.path) else { return }
            let fitted = min(box / image.size.width, box / image.size.height)
            let size = CGSize(width: image.size.width * fitted, height: image.size.height * fitted)
            let drawn = tinted == true ? image.withTintColor(colour, renderingMode: .alwaysTemplate) : image
            drawn.draw(in: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height))
        }
    }

    static func markBounds(_ mark: AnnotationMark) -> CGRect {
        if mark.kind == .text { return AnnotationTextLayout(mark).box.applying(mark.localToPage) }
        return CGRect(x: mark.x - mark.size / 2, y: mark.y - mark.size / 2, width: mark.size, height: mark.size)
            .insetBy(dx: -8, dy: -8).applying(mark.localToPage)
    }
}
