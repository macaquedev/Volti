import CoreGraphics
import UIKit

/// Finds the music on a rendered page: the bounding box of every pixel darker than a threshold.
enum CropDetector {
    private static let longestSide = 1600

    static func contentRect(of image: UIImage) -> CGRect? {
        guard let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0 else { return nil }
        let scale = min(1, CGFloat(longestSide) / CGFloat(max(cgImage.width, cgImage.height)))
        let width = max(1, Int((CGFloat(cgImage.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(cgImage.height) * scale).rounded()))
        guard let pixels = grayPixels(cgImage, width: width, height: height, quality: .medium) else { return nil }
        return CropViewport.contentBounds(pixels, width: width, height: height)
    }

    static func grayPixels(_ cgImage: CGImage, width: Int, height: Int, quality: CGInterpolationQuality) -> [UInt8]? {
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = quality
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}

extension UIImage {
    /// The image turned about its centre on white, same size.
    func turned(degrees: Double) -> UIImage {
        guard degrees != 0 else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            context.cgContext.rotate(by: degrees * .pi / 180)
            draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
        }
    }
}
