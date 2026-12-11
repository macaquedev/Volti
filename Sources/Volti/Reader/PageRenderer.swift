import Foundation
@preconcurrency import PDFKit
import UIKit

final class PageRenderer: @unchecked Sendable {
    static let previewScale: CGFloat = 0.25

    let pageCount: Int
    private let aspects: [CGFloat]
    private let foreground: RenderLane
    private let background: RenderLane
    private let images = NSCache<NSString, UIImage>()
    private let previews = NSCache<NSNumber, UIImage>()
    private let generationLock = NSLock()
    private var prefetchGeneration = 0

    init?(url: URL) {
        guard let first = PDFDocument(url: url), first.pageCount > 0, let second = PDFDocument(url: url) else { return nil }
        pageCount = first.pageCount
        aspects = (0..<first.pageCount).map { index in
            guard let page = first.page(at: index) else { return 0.77 }
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            return size.height > 0 ? size.width / size.height : 0.77
        }
        foreground = RenderLane(document: first, label: "volti.render.foreground", qos: .userInteractive)
        background = RenderLane(document: second, label: "volti.render.background", qos: .utility)
        images.totalCostLimit = 160 << 20
        previews.totalCostLimit = 24 << 20
    }

    func aspect(of index: Int) -> CGFloat { aspects.indices.contains(index) ? aspects[index] : 0.77 }

    func cachedImage(index: Int, pixelSize: CGSize) -> UIImage? {
        images.object(forKey: Self.key(index, pixelSize) as NSString)
    }

    func cachedPreview(index: Int) -> UIImage? {
        previews.object(forKey: NSNumber(value: index))
    }

    func preview(index: Int, pixelSize: CGSize) async -> UIImage? {
        if let hit = cachedPreview(index: index) { return hit }
        let small = Self.previewSize(for: pixelSize)
        let image = await foreground.render(index: index, size: small)
        if let image { previews.setObject(image, forKey: NSNumber(value: index), cost: Self.cost(of: image)) }
        return image
    }

    func image(index: Int, pixelSize: CGSize) async -> UIImage? {
        let key = Self.key(index, pixelSize)
        if let hit = images.object(forKey: key as NSString) { return hit }
        let image = await foreground.render(index: index, size: pixelSize)
        if let image { images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image)) }
        return image
    }

    func prefetch(_ requests: [(index: Int, size: CGSize)]) {
        let generation = bumpGeneration()
        for (index, size) in requests where aspects.indices.contains(index) {
            let key = Self.key(index, size)
            if images.object(forKey: key as NSString) != nil { continue }
            background.async { [self] document in
                guard isCurrent(generation), images.object(forKey: key as NSString) == nil else { return }
                guard let image = RenderLane.draw(document, index: index, size: size) else { return }
                images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                if previews.object(forKey: NSNumber(value: index)) == nil {
                    let small = Self.previewSize(for: size)
                    if let preview = RenderLane.draw(document, index: index, size: small) {
                        previews.setObject(preview, forKey: NSNumber(value: index), cost: Self.cost(of: preview))
                    }
                }
            }
        }
    }

    private func bumpGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        prefetchGeneration += 1
        return prefetchGeneration
    }

    private func isCurrent(_ generation: Int) -> Bool {
        generationLock.lock()
        defer { generationLock.unlock() }
        return generation == prefetchGeneration
    }

    private static func previewSize(for size: CGSize) -> CGSize {
        CGSize(width: max(1, (size.width * previewScale).rounded()), height: max(1, (size.height * previewScale).rounded()))
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    private static func key(_ index: Int, _ size: CGSize) -> String {
        "\(index)@\(Int(size.width))x\(Int(size.height))"
    }
}

private final class RenderLane: @unchecked Sendable {
    private let document: PDFDocument
    private let queue: DispatchQueue

    init(document: PDFDocument, label: String, qos: DispatchQoS) {
        self.document = document
        queue = DispatchQueue(label: label, qos: qos)
    }

    func async(_ work: @escaping @Sendable (PDFDocument) -> Void) {
        queue.async { [self] in work(document) }
    }

    func render(index: Int, size: CGSize) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                continuation.resume(returning: Self.draw(document, index: index, size: size))
            }
        }
    }

    static func draw(_ document: PDFDocument, index: Int, size: CGSize) -> UIImage? {
        document.page(at: index)?.thumbnail(of: size, for: .cropBox)
    }
}
