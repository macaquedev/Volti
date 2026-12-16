import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(PencilKit) && canImport(UIKit)
import PencilKit
import UIKit
#endif

/// Text layout and stamp glyphs retain their original local units. Rotating a
/// page changes its displayed width, so turning the face alone is insufficient.
struct MarkOrientation: Codable, Hashable, Sendable {
    let degrees: Int
    let scale: Double

    init(degrees: Int, scale: Double) {
        self.degrees = degrees
        self.scale = scale
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        degrees = try values.decode(Int.self, forKey: .degrees)
        scale = try values.decode(Double.self, forKey: .scale)
        guard [0, 90, 180, 270].contains(degrees), scale.isFinite, scale > 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                     debugDescription: "Invalid annotation orientation."))
        }
    }

    func vector(_ point: CGPoint) -> CGPoint {
        let x = point.x * scale, y = point.y * scale
        switch degrees {
        case 90: return CGPoint(x: -y, y: x)
        case 180: return CGPoint(x: -x, y: -y)
        case 270: return CGPoint(x: y, y: -x)
        default: return CGPoint(x: x, y: y)
        }
    }

    #if canImport(CoreGraphics)
    var linear: CGAffineTransform {
        let x = vector(CGPoint(x: 1, y: 0)), y = vector(CGPoint(x: 0, y: 1))
        return CGAffineTransform(a: x.x, b: x.y, c: y.x, d: y.y, tx: 0, ty: 0)
    }
    #endif
}

#if canImport(CoreGraphics)
extension AnnotationMark {
    /// The anchor is either a stamp/legacy text centre or a text box's top-left.
    var localToPage: CGAffineTransform {
        guard let orientation else { return .identity }
        let mapped = orientation.vector(CGPoint(x: x, y: y))
        var result = orientation.linear
        result.tx = x - mapped.x
        result.ty = y - mapped.y
        return result
    }
}
#endif

/// An occurrence of a physical source page in a new document. Native
/// annotations use a top-left origin after the source PDF's own /Rotate.
struct AnnotationPageCopy: Sendable {
    let page: Int
    let turn: MarkOrientation?
    private let offset: CGPoint

    init(page: Int) {
        self.page = page
        turn = nil
        offset = .zero
    }

    init(page: Int, rotation: Int, displayedSize size: CGSize) throws {
        let degrees = (rotation % 360 + 360) % 360
        guard degrees.isMultiple(of: 90), size.width > 0, size.height > 0 else {
            throw AnnotationStore.CommitError.invalid
        }
        let ratio = size.width / size.height
        let width = AnnotationSpace.width
        let height = width / ratio
        guard ratio > 0, ratio.isFinite, height.isFinite else { throw AnnotationStore.CommitError.invalid }
        self.page = page
        let swapped = degrees % 180 != 0
        turn = degrees == 0 ? nil : MarkOrientation(degrees: degrees, scale: swapped ? ratio : 1)
        switch degrees {
        case 90: offset = CGPoint(x: width, y: 0)
        case 180: offset = CGPoint(x: width, y: height)
        case 270: offset = CGPoint(x: 0, y: width * ratio)
        default: offset = .zero
        }
    }

    func place(_ mark: inout AnnotationMark) {
        mark.page = page
        guard let turn else { return }
        let anchor = turn.vector(CGPoint(x: mark.x, y: mark.y))
        mark.x = anchor.x + offset.x
        mark.y = anchor.y + offset.y
        let degrees = ((mark.orientation?.degrees ?? 0) + turn.degrees) % 360
        let scale = (mark.orientation?.scale ?? 1) * turn.scale
        mark.orientation = degrees == 0 && abs(scale - 1) < 1e-10 ? nil : MarkOrientation(degrees: degrees, scale: scale)
    }

    func rotated(_ data: Data, drawing: Bool) throws -> Data {
        guard let turn else { return data }
        #if canImport(PencilKit) && canImport(UIKit)
        if drawing {
            var transform = turn.linear
            transform.tx = offset.x
            transform.ty = offset.y
            return try PKDrawing(data: data).transformed(using: transform).dataRepresentation()
        }
        guard let image = RasterImage.decode(data) else { throw CocoaError(.fileReadCorruptFile) }
        let swapped = turn.degrees % 180 != 0
        let width = swapped ? image.height : image.width
        let height = swapped ? image.width : image.height
        guard let context = RasterImage.context(width: width, height: height) else { throw CocoaError(.fileWriteUnknown) }
        // Rotate native pixels without resampling or changing resolution.
        let linear = MarkOrientation(degrees: turn.degrees, scale: 1).linear
        let bounds = RasterImage.bounds(of: image)
        let rotated = bounds.applying(linear)
        context.translateBy(x: -rotated.minX, y: -rotated.minY)
        context.concatenate(linear)
        context.drawUpright(image, in: bounds)
        guard let result = context.makeImage(), let png = RasterImage.encodePNG(result) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}
