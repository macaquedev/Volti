import Foundation
@preconcurrency import PDFKit
import UIKit

final class RenderToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

final class PageRenderer: @unchecked Sendable {
    static let previewScale: CGFloat = 0.25

    let pageCount: Int
    private let metadata: PDFDocument
    private let aspectLock = NSLock()
    private var aspects: [Int: CGFloat] = [:]
    private var crops: [Int: CGRect] = [:]
    private let foreground: RenderLane
    private let background: RenderLane
    private let images = NSCache<NSString, UIImage>()
    private let previews = NSCache<NSNumber, UIImage>()
    private let generationLock = NSLock()
    private var prefetchGeneration = 0

    static func load(url: URL) async -> PageRenderer? {
        await Task.detached(priority: .userInitiated) { PageRenderer(url: url) }.value
    }

    init?(url: URL) {
        guard let first = PDFDocument(url: url), first.pageCount > 0,
              let second = PDFDocument(url: url), let third = PDFDocument(url: url) else { return nil }
        pageCount = first.pageCount
        metadata = third
        foreground = RenderLane(document: first, label: "volti.render.foreground", qos: .userInteractive)
        background = RenderLane(document: second, label: "volti.render.background", qos: .utility)
        images.totalCostLimit = 160 << 20
        previews.totalCostLimit = 24 << 20
    }

    /// Aspect of what the reader shows: the page's visible crop region.
    func aspect(of index: Int) -> CGFloat {
        let crop = crop(of: index)
        return pageAspect(of: index) * crop.width / crop.height
    }

    /// Aspect of the whole page, which annotation space is laid out against.
    func pageAspect(of index: Int) -> CGFloat {
        guard (0..<pageCount).contains(index) else { return 0.77 }
        aspectLock.lock()
        defer { aspectLock.unlock() }
        if let known = aspects[index] { return known }
        var value: CGFloat = 0.77
        if let page = metadata.page(at: index) {
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            if size.height > 0 { value = size.width / size.height }
        }
        aspects[index] = value
        return value
    }

    func crop(of index: Int) -> CGRect {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return crops[index] ?? PageCrop.full
    }

    /// Replaces every page's crop and drops images rendered for the old ones.
    func setCrops(_ newCrops: [Int: CGRect]) {
        aspectLock.lock()
        crops = newCrops.filter { !PageCrop.isFull($0.value) }
        aspectLock.unlock()
        images.removeAllObjects()
        previews.removeAllObjects()
        generationLock.lock()
        prefetchGeneration += 1
        generationLock.unlock()
    }

    func cachedImage(index: Int, pixelSize: CGSize) -> UIImage? {
        images.object(forKey: Self.key(index, pixelSize) as NSString)
    }

    func cachedPreview(index: Int) -> UIImage? {
        previews.object(forKey: NSNumber(value: index))
    }

    func preview(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        if let hit = cachedPreview(index: index) { return hit }
        let small = Self.previewSize(for: pixelSize)
        let image = await foreground.render(index: index, size: small, crop: crop(of: index), token: token)
        if let image { previews.setObject(image, forKey: NSNumber(value: index), cost: Self.cost(of: image)) }
        return image
    }

    func image(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        let key = Self.key(index, pixelSize)
        if let hit = images.object(forKey: key as NSString) { return hit }
        let image = await foreground.render(index: index, size: pixelSize, crop: crop(of: index), token: token)
        if let image { images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image)) }
        return image
    }

    func prefetch(_ requests: [(index: Int, size: CGSize)]) {
        let generation = bumpGeneration()
        for (index, size) in requests where (0..<pageCount).contains(index) {
            let key = Self.key(index, size)
            let crop = crop(of: index)
            if images.object(forKey: key as NSString) != nil { continue }
            background.async { [self] document in
                guard isCurrent(generation), images.object(forKey: key as NSString) == nil else { return }
                guard let image = RenderLane.draw(document, index: index, size: size, crop: crop) else { return }
                images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                if previews.object(forKey: NSNumber(value: index)) == nil {
                    let small = Self.previewSize(for: size)
                    if let preview = RenderLane.draw(document, index: index, size: small, crop: crop) {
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

    func render(index: Int, size: CGSize, crop: CGRect, token: RenderToken?) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if token?.isCancelled == true {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.draw(document, index: index, size: size, crop: crop))
            }
        }
    }

    /// Other apps' annotations draw with the page; Volti's own, written into the file for
    /// other readers, are left to the annotation overlay.
    static func draw(_ document: PDFDocument, index: Int, size: CGSize, crop: CGRect) -> UIImage? {
        guard let page = document.page(at: index) else { return nil }
        for annotation in page.annotations where isVolti(annotation) { page.removeAnnotation(annotation) }
        guard !PageCrop.isFull(crop) else { return page.thumbnail(of: size, for: .cropBox) }
        let whole = CGSize(width: (size.width / crop.width).rounded(), height: (size.height / crop.height).rounded())
        guard let full = page.thumbnail(of: whole, for: .cropBox).cgImage else { return nil }
        let region = CGRect(
            x: crop.minX * CGFloat(full.width), y: crop.minY * CGFloat(full.height),
            width: crop.width * CGFloat(full.width), height: crop.height * CGFloat(full.height)).integral
        guard let part = full.cropping(to: region) else { return nil }
        return UIImage(cgImage: part, scale: 1, orientation: .up)
    }

    private static func isVolti(_ annotation: PDFAnnotation) -> Bool {
        (annotation.value(forAnnotationKey: .name) as? String)?.hasPrefix(PDFAnnotationWriter.namePrefix) ?? false
    }
}
