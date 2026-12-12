import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pixel operations on raster annotation layers. Every context made here is flipped to a top-left
/// origin, so rects and paths are in image pixels as they appear on the page.
enum RasterImage {
    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }

    static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func bounds(of image: CGImage) -> CGRect {
        CGRect(x: 0, y: 0, width: image.width, height: image.height)
    }

    static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        return context
    }

    /// A copy of `image` with `edit` applied on top, in the image's own pixel space.
    static func edited(_ image: CGImage, _ edit: (CGContext) -> Void) -> CGImage? {
        guard let context = context(width: image.width, height: image.height) else { return nil }
        context.drawUpright(image, in: bounds(of: image))
        edit(context)
        return context.makeImage()
    }

    /// An independent copy of the pixels of `image` inside `rect`, optionally only those inside `clip`.
    static func patch(of image: CGImage, in rect: CGRect, clip: CGPath? = nil) -> CGImage? {
        guard let context = context(width: Int(rect.width), height: Int(rect.height)) else { return nil }
        context.translateBy(x: -rect.minX, y: -rect.minY)
        if let clip {
            context.addPath(clip)
            context.clip()
        }
        context.drawUpright(image, in: bounds(of: image))
        return context.makeImage()
    }

    static func pasting(_ patch: CGImage, into image: CGImage, at rect: CGRect) -> CGImage? {
        edited(image) { context in
            context.clear(rect)
            context.drawUpright(patch, in: rect)
        }
    }

    /// Premultiplied pixels are all-zero exactly when transparent, so rows compare against zeros.
    static func isTransparent(_ image: CGImage) -> Bool {
        guard let context = context(width: image.width, height: image.height), let data = context.data else { return false }
        context.drawUpright(image, in: bounds(of: image))
        let rowLength = image.width * 4
        let zeros = [UInt8](repeating: 0, count: rowLength)
        for row in 0..<image.height where memcmp(data + row * context.bytesPerRow, zeros, rowLength) != 0 {
            return false
        }
        return true
    }

    /// The pixel rect covered by `rect`, grown to whole pixels and clamped to the image.
    static func pixelRect(_ rect: CGRect, in image: CGImage) -> CGRect? {
        let clamped = rect.integral.intersection(bounds(of: image))
        return clamped.isNull || clamped.isEmpty ? nil : clamped
    }
}

extension CGContext {
    /// Draws `image` the right way up in a context flipped to a top-left origin.
    func drawUpright(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: 0, y: rect.minY + rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: rect)
        restoreGState()
    }
}
