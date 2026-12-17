@preconcurrency import PDFKit
import UIKit

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, UIImage>()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "volti.thumbnails"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    init() { cache.totalCostLimit = 48 << 20 }

    func thumbnail(for source: PDFSource, key: String, size: CGSize, page: Int = 0,
                   bookmarkRange: Range<Int>? = nil) async -> UIImage? {
        guard !Task.isCancelled, page >= 0 else { return nil }
        // Only a previously verified bookmark preview can satisfy this request.
        // Include the upper bound so a longer invalid range cannot hit a shorter one.
        let identity: String
        if let bookmarkRange {
            guard source.pages == nil, bookmarkRange.lowerBound >= 0, bookmarkRange.contains(page) else { return nil }
            identity = "bookmark-\(bookmarkRange.upperBound)-\(key)"
        } else {
            identity = key
        }
        let cacheKey = Self.cacheKey(identity, size)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let token = RenderToken()
        let image: UIImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.addOperation {
                    let image = Self.render(source, page: page, size: size, bookmarkRange: bookmarkRange, token: token)
                    continuation.resume(returning: image)
                }
            }
        } onCancel: { token.cancel() }
        guard !Task.isCancelled else { return nil }
        if let image { cache.setObject(image, forKey: cacheKey, cost: Int(size.width * size.height * 4)) }
        return image
    }

    private static func render(_ source: PDFSource, page: Int, size: CGSize,
                               bookmarkRange: Range<Int>?, token: RenderToken) -> UIImage? {
        guard !token.isCancelled else { return nil }
        let document: PDFDocument
        if let bookmarkRange {
            // Keep digest verification without assembling a PDF for the entire bookmark.
            guard let data = try? source.data(), !token.isCancelled,
                  let parent = PDFDocument(data: data), bookmarkRange.upperBound <= parent.pageCount else { return nil }
            document = parent
        } else {
            guard let original = try? source.document() else { return nil }
            document = original
        }
        guard !token.isCancelled, page < document.pageCount else { return nil }
        return document.page(at: page)?.thumbnail(of: size, for: .cropBox)
    }

    private static func cacheKey(_ key: String, _ size: CGSize) -> NSString {
        "\(key)-\(Int(size.width))x\(Int(size.height))" as NSString
    }
}
