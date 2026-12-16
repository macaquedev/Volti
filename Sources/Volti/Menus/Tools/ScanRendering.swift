import CoreImage
import UIKit
import Vision

/// Render thumbnails and PDF pages from the original. Keep the expensive CIContext off the UI thread.
actor ScanRendering {
    static let shared = ScanRendering()
    private let context = CIContext(options: [.cacheIntermediates: false])

    private func source(_ page: ScanPage, limit: CGFloat?) throws -> CIImage {
        guard var image = CIImage(data: page.original, options: [.applyOrientationProperty: true]),
              !image.extent.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        if let limit {
            let scale = min(1, limit / max(image.extent.width, image.extent.height))
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        for _ in 0..<page.turns { image = image.oriented(.right) }
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    func detectCorners(_ page: ScanPage) throws -> ScanCorners {
        let image = try source(page, limit: 1400)
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 1
        request.minimumSize = 0.3
        request.minimumConfidence = 0.6
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        var corners = ScanCorners()
        if let rectangle = request.results?.first {
            let vertices = [rectangle.topLeft, rectangle.topRight, rectangle.bottomRight, rectangle.bottomLeft]
            for (index, vertex) in vertices.enumerated() {
                corners.move(index, to: CGPoint(x: vertex.x, y: 1 - vertex.y))
            }
        }
        return corners
    }

    func render(_ page: ScanPage, limit: CGFloat? = nil, cropping: Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        var image = try source(page, limit: limit)
        if !cropping, page.corners != ScanCorners() {
            let size = image.extent.size
            let vertices = page.corners.points.map { CIVector(x: $0.x * size.width, y: (1 - $0.y) * size.height) }
            image = image.applyingFilter("CIPerspectiveCorrection", parameters: [
                "inputTopLeft": vertices[0], "inputTopRight": vertices[1],
                "inputBottomRight": vertices[2], "inputBottomLeft": vertices[3]
            ])
        }
        let controls = page.adjustments
        if controls.enhanced {
            for filter in image.autoAdjustmentFilters(options: [.redEye: false]) {
                filter.setValue(image, forKey: kCIInputImageKey)
                if let result = filter.outputImage { image = result }
            }
        }
        image = image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: controls.brightness, kCIInputContrastKey: controls.contrast,
            kCIInputSaturationKey: controls.saturation
        ])
        guard let result = context.createCGImage(image, from: image.extent) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return result
    }

    func write(_ pages: [ScanPage], to url: URL) throws {
        let letter = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: letter)
        var failed: Error?
        try renderer.writePDF(to: url) { pdf in
            for page in pages {
                do {
                    try autoreleasepool {
                        let image = UIImage(cgImage: try render(page))
                        let size = image.size
                        let bounds = size.width > size.height ? CGRect(x: 0, y: 0, width: 792, height: 612) : letter
                        pdf.beginPage(withBounds: bounds, pageInfo: [:])
                        let fit = bounds.size.fittingPage(aspect: size.width / size.height)
                        image.draw(in: CGRect(x: (bounds.width - fit.width) / 2, y: (bounds.height - fit.height) / 2,
                                              width: fit.width, height: fit.height))
                    }
                } catch { failed = error; break }
            }
        }
        if let failed { throw failed }
    }
}
