import CoreGraphics
import UIKit

/// Estimates how far a scanned page is tilted from the sharpness of its staff lines: the right
/// tilt makes dark pixels pile into few rows.
enum SkewDetector {
    private static let sampleWidth = 900
    private static let darkLevel: UInt8 = 190

    /// Degrees to turn the page clockwise to level it, within ±`PageAdjustments.maximumAngle`.
    static func correction(for image: UIImage) -> Double? {
        guard let cgImage = image.cgImage, cgImage.width > 0 else { return nil }
        let width = sampleWidth
        let height = max(1, Int((Double(width) * Double(cgImage.height) / Double(cgImage.width)).rounded()))
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var dark: [(x: Double, y: Double)] = []
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < darkLevel {
                dark.append((Double(x - width / 2), Double(y - height / 2)))
            }
        }
        guard dark.count > 200 else { return nil }
        let limit = PageAdjustments.maximumAngle
        let coarse = stride(from: -limit, through: limit, by: 0.25).max { sharpness(dark, tilt: $0, rows: height) < sharpness(dark, tilt: $1, rows: height) } ?? 0
        let best = stride(from: coarse - 0.25, through: coarse + 0.25, by: 0.05).max {
            sharpness(dark, tilt: $0, rows: height) < sharpness(dark, tilt: $1, rows: height)
        } ?? coarse
        return abs(best) < 0.1 ? 0 : -best
    }

    private static func sharpness(_ dark: [(x: Double, y: Double)], tilt: Double, rows: Int) -> Double {
        let slope = tan(tilt * .pi / 180)
        let span = rows * 2
        var bins = [Int](repeating: 0, count: span)
        for point in dark {
            let row = Int((point.y - point.x * slope).rounded()) + span / 2
            if row >= 0, row < span { bins[row] += 1 }
        }
        return bins.reduce(0.0) { $0 + Double($1) * Double($1) }
    }
}
