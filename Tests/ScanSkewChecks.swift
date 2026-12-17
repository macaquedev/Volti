import Foundation

// Compile alongside Menus/Tools/SkewDetector.swift on the host.
@main
struct ScanSkewChecks {
    static func main() {
        let letter = SkewDetector.sampleSize(width: 612, height: 792)
        precondition(letter?.width == 900 && letter?.height == 1165)
        let tall = SkewDetector.sampleSize(width: 100, height: 400)
        precondition(tall?.width == 400 && tall?.height == 1600)
        precondition(SkewDetector.sampleSize(width: 1, height: Int.max) == nil)
        precondition(SkewDetector.sampleSize(width: 0, height: 100) == nil)
        precondition(SkewDetector.correction([], width: 10, height: 10) == nil)

        let width = 900, height = 320
        var pixels = [UInt8](repeating: 255, count: width * height)
        precondition(SkewDetector.correction(pixels, width: width, height: height) == nil)
        for tilt in [-5.2, -5.0, -3, 0, 3, 5, 5.2] {
            pixels = [UInt8](repeating: 255, count: width * height)
            for x in 0..<width {
                let shift = Int((Double(x - width / 2) * tan(tilt * .pi / 180)).rounded())
                for row in stride(from: 80, through: 240, by: 10) {
                    pixels[(row + shift) * width + x] = 0
                }
            }
            let correction = SkewDetector.correction(pixels, width: width, height: height)!
            precondition(abs(correction) <= 5)
            precondition(abs(correction + min(5, max(-5, tilt))) < 0.001)
        }
        print("Scan sample bounds, blank input, staff correction and ±5° limit passed")
    }
}
