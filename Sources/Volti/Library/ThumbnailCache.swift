import PDFKit
import UIKit

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "volti.thumbnails", qos: .utility, attributes: .concurrent)

    func thumbnail(for url: URL, key: String, size: CGSize) async -> UIImage? {
        let cacheKey = "\(key)-\(Int(size.width))x\(Int(size.height))" as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        let image: UIImage? = await withCheckedContinuation { continuation in
            queue.async {
                let image = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: size, for: .cropBox)
                continuation.resume(returning: image)
            }
        }
        if let image { cache.setObject(image, forKey: cacheKey) }
        return image
    }
}
