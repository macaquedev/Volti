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

    let physicalCount: Int
    private let metadata: PDFDocument
    private let aspectLock = NSLock()
    private var aspects: [Int: CGFloat] = [:]
    private var adjustments = PageAdjustments()
    private var frames: [PageFrame] = []
    private let foreground: RenderLane
    private let background: RenderLane
    // A render already in flight may finish after a crop or margin change. Keep those
    // results in the old cache so they can never replace a newly adjusted page.
    private final class RenderCache: @unchecked Sendable {
        let images = NSCache<NSString, UIImage>()
        let previews = NSCache<NSNumber, UIImage>()

        init() {
            images.totalCostLimit = 160 << 20
            previews.totalCostLimit = 24 << 20
        }
    }

    private var renderCache = RenderCache()
    private var cache: RenderCache {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return renderCache
    }
    private var marginZoom = 1.0
    private let generationLock = NSLock()
    private var prefetchGeneration = 0

    static func load(source: PDFSource) async -> PageRenderer? {
        await Task.detached(priority: .userInitiated) { PageRenderer(source: source) }.value
    }

    init?(source: PDFSource) {
        guard let open = try? source.opener(), let first = open(), first.pageCount > 0,
              let second = open(), let third = open() else { return nil }
        physicalCount = first.pageCount
        metadata = third
        foreground = RenderLane(document: first, label: "volti.render.foreground", qos: .userInteractive)
        background = RenderLane(document: second, label: "volti.render.background", qos: .utility)
        frames = (0..<first.pageCount).map { PageFrame(physical: $0, region: PageCrop.full, angle: 0, aspect: 0, isSplit: false) }
    }

    /// Reader pages: one per physical page, two for a split page.
    var pageCount: Int {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return frames.count
    }

    /// Aspect of what the reader shows: the page's visible region.
    func aspect(of index: Int) -> CGFloat {
        let frame = frame(of: index)
        return frame.aspect * frame.region.width / frame.region.height
    }

    /// Aspect of the whole physical page, which annotation space is laid out against.
    func pageAspect(of physical: Int) -> CGFloat {
        guard (0..<physicalCount).contains(physical) else { return 0.77 }
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return knownAspect(of: physical)
    }

    private func knownAspect(of physical: Int) -> CGFloat {
        if let known = aspects[physical] { return known }
        var value: CGFloat = 0.77
        if let page = metadata.page(at: physical) {
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            if size.width > 0, size.height > 0 { value = size.width / size.height }
        }
        aspects[physical] = value
        return value
    }

    func frame(of index: Int) -> PageFrame {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        guard frames.indices.contains(index) else {
            return PageFrame(physical: max(0, min(index, physicalCount - 1)), region: PageCrop.full, angle: 0, aspect: 0.77, isSplit: false)
        }
        var frame = frames[index]
        frame.aspect = knownAspect(of: frame.physical)
        return frame
    }

    func crop(of index: Int) -> CGRect { frame(of: index).region }
    func physical(of index: Int) -> Int { frame(of: index).physical }

    /// The first reader page showing a physical page; where `point` is given, the half that holds it.
    func virtualPage(of physical: Int, containing point: CGPoint? = nil) -> Int {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        let shown = frames.indices.filter { frames[$0].physical == physical }
        guard let first = shown.first else { return max(0, min(frames.count - 1, physical)) }
        guard let point else { return first }
        return shown.first { frame(withAspectAt: $0).contains(x: point.x, y: point.y) } ?? first
    }

    func virtualPage(for position: LastPosition) -> Int {
        let first = virtualPage(of: position.page)
        let target = first + position.half
        return target < pageCount && physical(of: target) == position.page ? target : first
    }

    private func frame(withAspectAt index: Int) -> PageFrame {
        var frame = frames[index]
        frame.aspect = knownAspect(of: frame.physical)
        return frame
    }

    var adjustmentsInUse: PageAdjustments {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return adjustments
    }

    /// Replaces every page's adjustments, rebuilds the reader pages and drops images rendered for the old ones.
    func setAdjustments(_ new: PageAdjustments, marginZoom: Double) {
        aspectLock.lock()
        var cleaned = new
        cleaned.crops = new.crops.filter { !PageCrop.isFull($0.value) }
        cleaned.angles = new.angles.filter { abs($0.value) > 0.001 }
        let zoom = MarginZoom.clamped(marginZoom)
        guard cleaned != adjustments || zoom != self.marginZoom else {
            aspectLock.unlock()
            return
        }
        self.marginZoom = zoom
        adjustments = cleaned
        var built: [PageFrame] = []
        for physical in 0..<physicalCount {
            let angle = cleaned.angles[physical] ?? 0
            let regions = cleaned.regions(physical, marginZoom: zoom)
            for region in regions {
                built.append(PageFrame(physical: physical, region: region, angle: angle, aspect: 0, isSplit: regions.count == 2))
            }
        }
        frames = built
        renderCache = RenderCache()
        aspectLock.unlock()
        generationLock.lock()
        prefetchGeneration += 1
        generationLock.unlock()
    }

    func cachedImage(index: Int, pixelSize: CGSize) -> UIImage? {
        cache.images.object(forKey: Self.key(index, pixelSize) as NSString)
    }

    func cachedPreview(index: Int) -> UIImage? {
        cache.previews.object(forKey: NSNumber(value: index))
    }

    /// PDF layer selections and their thumbnail use the whole sheet, even if
    /// the reader only shows a cropped or split portion of it.
    func originalPageImage(physical: Int, width: CGFloat) async -> UIImage? {
        let aspect = pageAspect(of: physical)
        let size = CGSize(width: width, height: min(width / aspect, 4096)).fittingPage(aspect: aspect)
        let frame = PageFrame(physical: physical, region: PageCrop.full, angle: 0, aspect: aspect, isSplit: false)
        return await foreground.render(index: physical, size: size, frame: frame, token: nil)
    }

    func preview(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        let previews = cache.previews
        if let hit = previews.object(forKey: NSNumber(value: index)) { return hit }
        let small = Self.previewSize(for: pixelSize)
        let image = await foreground.render(index: index, size: small, frame: frame(of: index), token: token)
        if let image { previews.setObject(image, forKey: NSNumber(value: index), cost: Self.cost(of: image)) }
        return image
    }

    func image(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        let images = cache.images
        let key = Self.key(index, pixelSize)
        if let hit = images.object(forKey: key as NSString) { return hit }
        let image = await foreground.render(index: index, size: pixelSize, frame: frame(of: index), token: token)
        if let image { images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image)) }
        return image
    }

    func prefetch(_ requests: [(index: Int, size: CGSize)]) {
        let generation = bumpGeneration()
        let batch = cache
        for (index, size) in requests where (0..<pageCount).contains(index) {
            let key = Self.key(index, size)
            let frame = frame(of: index)
            if batch.images.object(forKey: key as NSString) != nil { continue }
            background.async { [self] document in
                let images = batch.images, previews = batch.previews
                guard isCurrent(generation), images.object(forKey: key as NSString) == nil else { return }
                guard let image = RenderLane.draw(document, index: index, size: size, frame: frame) else { return }
                images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                if previews.object(forKey: NSNumber(value: index)) == nil {
                    let small = Self.previewSize(for: size)
                    if let preview = RenderLane.draw(document, index: index, size: small, frame: frame) {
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

    func render(index: Int, size: CGSize, frame: PageFrame, token: RenderToken?) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if token?.isCancelled == true {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.draw(document, index: index, size: size, frame: frame))
            }
        }
    }

    static func draw(_ document: PDFDocument, index: Int, size: CGSize, frame: PageFrame) -> UIImage? {
        guard let page = document.page(at: frame.physical) else { return nil }
        let crop = frame.region
        guard !PageCrop.isFull(crop) || frame.angle != 0 else { return page.thumbnail(of: size, for: .cropBox) }
        let whole = CGSize(width: (size.width / crop.width).rounded(), height: (size.height / crop.height).rounded())
        guard var full = page.thumbnail(of: whole, for: .cropBox).cgImage else { return nil }
        if frame.angle != 0 { full = rotated(full, degrees: frame.angle) ?? full }
        let region = CGRect(
            x: crop.minX * CGFloat(full.width), y: crop.minY * CGFloat(full.height),
            width: crop.width * CGFloat(full.width), height: crop.height * CGFloat(full.height)).integral
        guard let part = full.cropping(to: region) else { return nil }
        return UIImage(cgImage: part, scale: 1, orientation: .up)
    }

    /// Turns the page about its centre on white paper, keeping the bitmap size.
    private static func rotated(_ image: CGImage, degrees: Double) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: -degrees * .pi / 180)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }

}
