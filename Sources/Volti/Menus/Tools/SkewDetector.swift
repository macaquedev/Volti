import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Estimates how far a scanned page is tilted from the sharpness of its staff lines: the right
/// tilt makes dark pixels pile into few rows.
enum SkewDetector {
    private static let sampleWidth = 900
    private static let darkLevel: UInt8 = 190

    #if canImport(UIKit)
    static func correction(for image: UIImage) -> Double? {
        guard let cgImage = image.cgImage,
              let size = sampleSize(width: cgImage.width, height: cgImage.height),
              let pixels = CropDetector.grayPixels(cgImage, width: size.width, height: size.height, quality: .high)
        else { return nil }
        return correction(pixels, width: size.width, height: size.height)
    }
    #endif

    // A narrow source must not expand into an arbitrarily tall bitmap.
    static func sampleSize(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(Double(sampleWidth) / Double(width), 1600 / Double(height))
        let w = Int((Double(width) * scale).rounded())
        let h = Int((Double(height) * scale).rounded())
        guard w > 0, h > 0 else { return nil }
        return (w, h)
    }

    static func correction(_ pixels: [UInt8], width: Int, height: Int) -> Double? {
        guard width > 0, height > 0, pixels.count / width >= height else { return nil }
        var dark: [(x: Double, y: Double)] = []
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] < darkLevel {
                dark.append((Double(x - width / 2), Double(y - height / 2)))
            }
        }
        guard dark.count > 200 else { return nil }
        // Score each candidate once. Keep the fine search inside the same
        // ±5° range as the coarse pass, independent of the manual crop ruler.
        let limit = 5.0
        func strongest(from start: Double, through end: Double, by step: Double) -> Double {
            var best = 0.0, highest = -1.0
            for angle in stride(from: start, through: end, by: step) {
                let score = sharpness(dark, tilt: angle, rows: height)
                if score > highest { best = angle; highest = score }
            }
            return best
        }
        let coarse = strongest(from: -limit, through: limit, by: 0.25)
        let best = strongest(from: max(-limit, coarse - 0.25), through: min(limit, coarse + 0.25), by: 0.05)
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
