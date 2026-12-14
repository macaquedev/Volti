import CoreGraphics
import UIKit

/// Finds the music on a rendered page: the bounding box of every pixel darker than a threshold.
enum CropDetector {
    private static let sampleWidth = 400
    private static let margin: CGFloat = 0.015

    /// `sensitivity` runs 0...1; higher ignores fainter marks and crops tighter.
    static func contentRect(of image: UIImage, sensitivity: Double) -> CGRect? {
        guard let cgImage = image.cgImage, cgImage.width > 0 else { return nil }
        let width = sampleWidth
        let height = max(1, Int((Double(width) * Double(cgImage.height) / Double(cgImage.width)).rounded()))
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let threshold = UInt8(250 - 150 * sensitivity)
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let box = CGRect(
            x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
            width: CGFloat(maxX - minX + 1) / CGFloat(width), height: CGFloat(maxY - minY + 1) / CGFloat(height))
        return PageCrop.normalised(box.insetBy(dx: -margin, dy: -margin))
    }
}
