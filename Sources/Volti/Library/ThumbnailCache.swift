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

    func cachedThumbnail(key: String, size: CGSize) -> UIImage? {
        cache.object(forKey: Self.cacheKey(key, size))
    }

    func thumbnail(for source: PDFSource, key: String, size: CGSize, page: Int = 0) async -> UIImage? {
        let cacheKey = Self.cacheKey(key, size)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let token = RenderToken()
        let image: UIImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.addOperation {
                    guard !token.isCancelled, let document = try? source.document(),
                          !token.isCancelled else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let index = min(max(page, 0), max(document.pageCount - 1, 0))
                    continuation.resume(returning: document.page(at: index)?.thumbnail(of: size, for: .cropBox))
                }
            }
        } onCancel: { token.cancel() }
        if let image { cache.setObject(image, forKey: cacheKey, cost: Int(size.width * size.height * 4)) }
        return image
    }

    private static func cacheKey(_ key: String, _ size: CGSize) -> NSString {
        "\(key)-\(Int(size.width))x\(Int(size.height))" as NSString
    }
}
