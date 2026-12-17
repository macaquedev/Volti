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

/// Frames carry absolute PDF indices for ink, links and crop geometry. Saved
/// positions count physical sheets from the start of this particular entry.
struct ReaderPageMap {
    let documentRange: Range<Int>
    let frames: [PageFrame]
    private let starts: [Int]

    init?(documentRange: Range<Int>, physicalCount: Int,
          adjustments: PageAdjustments = .init(), marginZoom: Double = 1) {
        guard !documentRange.isEmpty, documentRange.lowerBound >= 0,
              documentRange.upperBound <= physicalCount else { return nil }
        self.documentRange = documentRange
        var starts: [Int] = [], frames: [PageFrame] = []
        starts.reserveCapacity(documentRange.count)
        frames.reserveCapacity(documentRange.count)
        for physical in documentRange {
            starts.append(frames.count)
            let angle = adjustments.angles[physical] ?? 0
            let regions = adjustments.regions(physical, marginZoom: marginZoom)
            for region in regions {
                frames.append(PageFrame(physical: physical, region: region, angle: angle, aspect: 0, isSplit: regions.count == 2))
            }
        }
        self.starts = starts
        self.frames = frames
    }

    func firstFrame(of physical: Int) -> Int? {
        guard documentRange.contains(physical) else { return nil }
        return starts[physical - documentRange.lowerBound]
    }

    func position(of index: Int) -> LastPosition {
        let index = min(max(index, 0), frames.count - 1)
        let page = frames[index].physical - documentRange.lowerBound
        return LastPosition(page: page, half: index - starts[page])
    }

    func virtualPage(for position: LastPosition) -> Int {
        let first = starts[min(max(position.page, 0), starts.count - 1)]
        return position.half == 1 && frames[first].isSplit ? first + 1 : first
    }
}

final class PageRenderer: @unchecked Sendable {
    static let previewScale: CGFloat = 0.25

    let physicalCount: Int
    private let metadata: PDFDocument
    private let aspectLock = NSLock()
    private var aspects: [Int: CGFloat] = [:]
    private var linkRegions: [Int: [PDFInternalLink]] = [:]
    private var adjustments = PageAdjustments()
    private var pages: ReaderPageMap
    var documentRange: Range<Int> { aspectLock.withLock { pages.documentRange } }
    private let foreground: RenderLane
    private let background: RenderLane
    // A render already in flight may finish after a crop or margin change. Keep those
    // results in the old cache so they can never replace a newly adjusted page.
    private final class RenderCache: @unchecked Sendable {
        let images = NSCache<NSString, UIImage>()
        let previews = NSCache<NSNumber, UIImage>()
        let visibility: PDFAnnotationVisibility

        init(visibility: PDFAnnotationVisibility = .current) {
            self.visibility = visibility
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

    static func load(source: PDFSource, documentRange: Range<Int>) async -> PageRenderer? {
        await Task.detached(priority: .userInitiated) { PageRenderer(source: source, documentRange: documentRange) }.value
    }

    init?(source: PDFSource, documentRange: Range<Int>) {
        guard let open = try? source.opener(), let first = open(),
              let pages = ReaderPageMap(documentRange: documentRange, physicalCount: first.pageCount),
              let second = open(), let third = open(), second.pageCount == first.pageCount,
              third.pageCount == first.pageCount else { return nil }
        self.pages = pages
        physicalCount = first.pageCount
        metadata = third
        foreground = RenderLane(document: first, label: "volti.render.foreground", qos: .userInteractive)
        background = RenderLane(document: second, label: "volti.render.background", qos: .utility)
    }

    var pageCount: Int { aspectLock.withLock { pages.frames.count } }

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
            let size = page.displayedCropSize
            if size.width > 0, size.height > 0 { value = size.width / size.height }
        }
        aspects[physical] = value
        return value
    }

    func frame(of index: Int) -> PageFrame {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return frame(withAspectAt: min(max(0, index), pages.frames.count - 1))
    }

    func crop(of index: Int) -> CGRect { frame(of: index).region }
    func physical(of index: Int) -> Int { frame(of: index).physical }

    /// The first reader page showing a physical page; where `point` is given, the half that holds it.
    func virtualPage(of physical: Int, containing point: CGPoint? = nil) -> Int? {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        guard let first = pages.firstFrame(of: physical) else { return nil }
        guard let point, pages.frames[first].isSplit,
              frame(withAspectAt: first + 1).contains(x: point.x, y: point.y) else { return first }
        return first + 1
    }

    func virtualPage(for position: LastPosition) -> Int {
        aspectLock.withLock { pages.virtualPage(for: position) }
    }

    func position(of index: Int) -> LastPosition {
        aspectLock.withLock { pages.position(of: index) }
    }

    private func frame(withAspectAt index: Int) -> PageFrame {
        var frame = pages.frames[index]
        frame.aspect = knownAspect(of: frame.physical)
        return frame
    }

    var adjustmentsInUse: PageAdjustments {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        return adjustments
    }

    /// Replaces every page's adjustments, rebuilds the reader pages and drops images rendered for the old ones.
    func setAdjustments(_ new: PageAdjustments, marginZoom: Double, documentRange: Range<Int>) -> Bool {
        aspectLock.lock()
        var cleaned = new
        cleaned.crops = new.crops.filter { !PageCrop.isFull($0.value) }
        cleaned.angles = new.angles.filter { abs($0.value) > 0.001 }
        let zoom = MarginZoom.clamped(marginZoom)
        guard cleaned != adjustments || zoom != self.marginZoom || documentRange != pages.documentRange else {
            aspectLock.unlock()
            return true
        }
        guard let updated = ReaderPageMap(documentRange: documentRange, physicalCount: physicalCount,
                                         adjustments: cleaned, marginZoom: zoom) else {
            aspectLock.unlock()
            return false
        }
        self.marginZoom = zoom
        adjustments = cleaned
        pages = updated
        renderCache = RenderCache(visibility: renderCache.visibility)
        aspectLock.unlock()
        _ = bumpGeneration()
        return true
    }

    /// Refresh on reader activation and preference changes, deferring while
    /// editing. In-flight work can only fill its original cache.
    @discardableResult
    func refreshPDFAnnotationVisibility() -> Bool {
        let visibility = PDFAnnotationVisibility.current
        aspectLock.lock()
        guard renderCache.visibility != visibility else {
            aspectLock.unlock()
            return false
        }
        renderCache = RenderCache(visibility: visibility)
        aspectLock.unlock()
        _ = bumpGeneration()
        return true
    }

    /// Hit test a normalized reader slot. The caller navigates to a physical
    /// page, never a URL, script, or external document.
    func pdfLinkTarget(index: Int, at point: CGPoint) -> Int? {
        aspectLock.lock()
        defer { aspectLock.unlock() }
        guard renderCache.visibility.contains(.hyperlinks), pages.frames.indices.contains(index) else { return nil }
        let frame = self.frame(withAspectAt: index)
        if linkRegions[frame.physical] == nil {
            linkRegions[frame.physical] = metadata.page(at: frame.physical)?.internalLinks(in: metadata) ?? []
        }
        guard let target = PDFInternalLink.target(in: linkRegions[frame.physical] ?? [], frame: frame, at: point),
              pages.documentRange.contains(target) else { return nil }
        return target
    }

    func cachedImage(index: Int, pixelSize: CGSize) -> UIImage? {
        cache.images.object(forKey: Self.key(index, pixelSize) as NSString)
    }

    func cachedPreview(index: Int) -> UIImage? {
        cache.previews.object(forKey: NSNumber(value: index))
    }

    /// PDF layer selections and their thumbnail use the whole sheet, even if
    /// the reader only shows a cropped or split portion of it.
    func originalPageImage(physical: Int, width: CGFloat, scope: ReaderPageScope = .entry,
                           paperOnly: Bool = false) async -> UIImage? {
        let aspect = pageAspect(of: physical)
        let size = CGSize(width: width, height: min(width / aspect, 4096)).fittingPage(aspect: aspect)
        let frame = PageFrame(physical: physical, region: PageCrop.full, angle: 0, aspect: aspect, isSplit: false)
        return await cropPreview(frame: frame, size: size, scope: scope, paperOnly: paperOnly)
    }

    /// Editor previews are transient. Keep them out of the reader's committed caches.
    func cropPreview(frame: PageFrame, size: CGSize, scope: ReaderPageScope = .entry,
                     paperOnly: Bool = false) async -> UIImage? {
        guard scope.range(entry: documentRange, physicalCount: physicalCount).contains(frame.physical) else { return nil }
        let token = RenderToken()
        return await withTaskCancellationHandler {
            await foreground.render(size: size, frame: frame, visibility: paperOnly ? nil : cache.visibility, token: token)
        } onCancel: { token.cancel() }
    }

    func preview(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        guard (0..<pageCount).contains(index) else { return nil }
        let batch = cache
        let previews = batch.previews
        if let hit = previews.object(forKey: NSNumber(value: index)) { return hit }
        let small = Self.previewSize(for: pixelSize)
        let image = await foreground.render(size: small, frame: frame(of: index), visibility: batch.visibility, token: token)
        if let image { previews.setObject(image, forKey: NSNumber(value: index), cost: Self.cost(of: image)) }
        return image
    }

    func image(index: Int, pixelSize: CGSize, token: RenderToken? = nil) async -> UIImage? {
        guard (0..<pageCount).contains(index) else { return nil }
        let batch = cache
        let images = batch.images
        let key = Self.key(index, pixelSize)
        if let hit = images.object(forKey: key as NSString) { return hit }
        let image = await foreground.render(size: pixelSize, frame: frame(of: index), visibility: batch.visibility, token: token)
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
                guard let image = RenderLane.draw(document, size: size, frame: frame, visibility: batch.visibility) else { return }
                images.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                if previews.object(forKey: NSNumber(value: index)) == nil {
                    let small = Self.previewSize(for: size)
                    if let preview = RenderLane.draw(document, size: small, frame: frame, visibility: batch.visibility) {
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

    func render(size: CGSize, frame: PageFrame,
                visibility: PDFAnnotationVisibility?, token: RenderToken?) async -> UIImage? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if token?.isCancelled == true {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.draw(document, size: size, frame: frame, visibility: visibility))
            }
        }
    }

    static func draw(_ document: PDFDocument, size: CGSize, frame: PageFrame,
                     visibility mask: PDFAnnotationVisibility?) -> UIImage? {
        // A nil mask requests unannotated paper at exact pixel dimensions for analysis.
        let visibility = mask ?? []
        guard let page = document.page(at: frame.physical) else { return nil }
        // Each serial lane has its own private document. Only suppress marks
        // that the PDF itself allows to display, and restore them on every exit.
        let hidden: [PDFAnnotation] = visibility == .all ? [] : page.annotations.filter {
            $0.shouldDisplay && !visibility.shows($0.type)
        }
        for mark in hidden { mark.shouldDisplay = false }
        defer { for mark in hidden { mark.shouldDisplay = true } }
        let links = visibility.contains(.hyperlinks) ? page.internalLinks(in: document) : []
        let crop = frame.region
        if mask != nil, links.isEmpty, hidden.isEmpty, PageCrop.isFull(crop), frame.angle == 0 {
            return page.thumbnail(of: size, for: .cropBox)
        }
        // Allocate only the destination. A tiny crop can otherwise request a bitmap
        // tens of thousands of pixels wide. PDFKit also draws embedded annotations.
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0, crop.width > 0, crop.height > 0,
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let output = CGRect(x: 0, y: 0, width: width, height: height)
        let paper = PageCrop.paper(in: output, showing: crop)
        let bounds = page.displayedCropSize
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(output)
        // Core Graphics uses a bottom-left origin, unlike the top-left crop and ink.
        context.translateBy(x: paper.midX, y: output.height - paper.midY)
        context.rotate(by: -frame.angle * .pi / 180)
        context.translateBy(x: -paper.width / 2, y: -paper.height / 2)
        context.scaleBy(x: paper.width / bounds.width, y: paper.height / bounds.height)
        context.clip(to: CGRect(origin: .zero, size: bounds))
        context.saveGState()
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        for link in links {
            let rect = link.paperBounds
            context.setFillColor(red: 0.27, green: 0.61, blue: 0.78, alpha: 0.12)
            context.fill(rect)
            context.setStrokeColor(red: 0.27, green: 0.61, blue: 0.78, alpha: 1)
            context.stroke(rect.insetBy(dx: 0.3, dy: 0.3), width: 0.6)
        }
        guard let result = context.makeImage() else { return nil }
        return UIImage(cgImage: result)
    }
}

extension PDFPage {
    fileprivate func internalLinks(in document: PDFDocument) -> [PDFInternalLink] {
        guard let ref = pageRef else { return [] }
        let paper = CGRect(origin: .zero, size: displayedCropSize)
        guard !paper.isEmpty else { return [] }
        let transform = ref.getDrawingTransform(.cropBox, rect: paper, rotate: 0, preserveAspectRatio: false)
        return annotations.compactMap { mark in
            guard mark.shouldDisplay, PDFAnnotationVisibility.hyperlinks.shows(mark.type),
                  let action = mark.action as? PDFActionGoTo, let destination = action.destination.page,
                  destination.document === document else { return nil }
            let target = document.index(for: destination)
            guard (0..<document.pageCount).contains(target) else { return nil }
            return PDFInternalLink(bounds: mark.bounds.applying(transform), paper: paper, target: target)
        }
    }

    var displayedCropSize: CGSize {
        let size = bounds(for: .cropBox).size
        return rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }
}
