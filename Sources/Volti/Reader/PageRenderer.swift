import PDFKit
import UIKit

final class PageRenderer: @unchecked Sendable {
    let pageCount: Int
    private let document: PDFDocument
    private let aspects: [CGFloat]
    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "volti.page-renderer", qos: .userInitiated)

    init?(url: URL) {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        self.document = document
        pageCount = document.pageCount
        aspects = (0..<document.pageCount).map { index in
            guard let page = document.page(at: index) else { return 0.77 }
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
            return size.height > 0 ? size.width / size.height : 0.77
        }
        cache.countLimit = 8
    }

    func aspect(of index: Int) -> CGFloat { aspects[index] }

    func cachedImage(index: Int, pixelSize: CGSize) -> UIImage? {
        cache.object(forKey: Self.key(index, pixelSize))
    }

    func image(index: Int, pixelSize: CGSize) async -> UIImage? {
        let key = Self.key(index, pixelSize)
        if let hit = cache.object(forKey: key) { return hit }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let hit = cache.object(forKey: key) {
                    continuation.resume(returning: hit)
                    return
                }
                let image = document.page(at: index)?.thumbnail(of: pixelSize, for: .cropBox)
                if let image { cache.setObject(image, forKey: key) }
                continuation.resume(returning: image)
            }
        }
    }

    func prefetch(indices: [Int], pixelSize: (Int) -> CGSize) {
        for index in indices where aspects.indices.contains(index) {
            let size = pixelSize(index)
            if cachedImage(index: index, pixelSize: size) == nil {
                Task.detached(priority: .utility) { [self] in _ = await image(index: index, pixelSize: size) }
            }
        }
    }

    private static func key(_ index: Int, _ size: CGSize) -> NSString {
        "\(index)@\(Int(size.width))x\(Int(size.height))" as NSString
    }
}
