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

    func thumbnail(for url: URL, key: String, size: CGSize, page: Int = 0) async -> UIImage? {
        let cacheKey = Self.cacheKey(key, size)
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let image: UIImage? = await withCheckedContinuation { continuation in
            queue.addOperation {
                let document = PDFDocument(url: url)
                let index = min(max(page, 0), max((document?.pageCount ?? 1) - 1, 0))
                let image = document?.page(at: index)?.thumbnail(of: size, for: .cropBox)
                continuation.resume(returning: image)
            }
        }
        if let image { cache.setObject(image, forKey: cacheKey, cost: Int(size.width * size.height * 4)) }
        return image
    }

    private static func cacheKey(_ key: String, _ size: CGSize) -> NSString {
        "\(key)-\(Int(size.width))x\(Int(size.height))" as NSString
    }
}
