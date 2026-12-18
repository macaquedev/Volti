// Host stand-ins for UIKit's rendered image and bitmap accounting. The cache
// and overlay selection are production code staged by check-annotation.
final class UIImage {
    struct Bitmap { let bytesPerRow: Int, height: Int }
    let cgImage: Bitmap?
    let contents: [LayerContent]

    init(bytesPerRow: Int = 4, height: Int = 1, contents: [LayerContent] = []) {
        cgImage = bytesPerRow > 0 ? Bitmap(bytesPerRow: bytesPerRow, height: height) : nil
        self.contents = contents
    }
}

enum AnnotationRenderer {
    static func image(of contents: [LayerContent], size: CGSize, scale: CGFloat, crop: CGRect, angle: Double) -> UIImage? {
        contents.allSatisfy(\.isEmpty) ? nil : UIImage(contents: contents)
    }
}

@MainActor
enum ReaderOverlayChecks {
    private static let frame = PageFrame(
        physical: 0, region: CGRect(x: 0, y: 0, width: 1, height: 1), angle: 0, aspect: 1, isSplit: false)
    private static let size = CGSize(width: 100, height: 150)

    static func run() {
        checkKeysAndEviction()
        checkOverlaySelection()
        print("PASS: Reader overlays use exact keys and bounded LRU storage, invalidate edits, and bypass live and external content")
    }

    private static func checkKeysAndEviction() {
        let cache = ReaderOverlayCache()
        func key(_ frame: PageFrame = frame, size: CGSize = size, scale: CGFloat = 2, revision: Int = 0)
            -> ReaderOverlayCache.Key {
            ReaderOverlayCache.Key(frame: frame, size: size, scale: scale, revision: revision)
        }
        let image = UIImage()
        cache.insert(image, for: key())
        precondition(cache.image(for: key()) === image)
        var other = frame
        other.physical += 1
        precondition(cache.image(for: key(other)) == nil)
        other = frame
        other.region.size.width = frame.region.width.nextDown
        precondition(cache.image(for: key(other)) == nil)
        other = frame
        other.angle = 1
        precondition(cache.image(for: key(other)) == nil)
        other = frame
        other.aspect = 2
        precondition(cache.image(for: key(other)) == nil)
        other = frame
        other.isSplit = true
        precondition(cache.image(for: key(other)) == nil)
        precondition(cache.image(for: key(size: CGSize(width: size.width.nextUp, height: size.height))) == nil)
        precondition(cache.image(for: key(scale: CGFloat(2).nextUp)) == nil)
        precondition(cache.image(for: key(revision: 1)) == nil)
        cache.insert(image, for: key(revision: 1))
        precondition(cache.image(for: key()) == nil)

        cache.removeAll()
        precondition(cache.image(for: key(revision: 1)) == nil)
        for scale in 1...4 { cache.insert(image, for: key(scale: CGFloat(scale))) }
        precondition(cache.image(for: key(scale: 1)) === image)
        cache.insert(image, for: key(scale: 5))
        precondition(cache.image(for: key(scale: 2)) == nil)
        for scale in [1, 3, 4, 5] { precondition(cache.image(for: key(scale: CGFloat(scale))) === image) }

        cache.removeAll()
        let row = 1024 * 1024
        let page = UIImage(bytesPerRow: 2048 * 8, height: 2732)
        for scale in 1...3 { cache.insert(page, for: key(scale: CGFloat(scale))) }
        for scale in 1...3 { precondition(cache.image(for: key(scale: CGFloat(scale))) === page) }
        cache.removeAll()
        let halfBudget = UIImage(bytesPerRow: row, height: 72)
        cache.insert(halfBudget, for: key(scale: 1))
        cache.insert(halfBudget, for: key(scale: 2))
        precondition(cache.image(for: key(scale: 1)) === halfBudget)
        cache.insert(image, for: key(scale: 3))
        precondition(cache.image(for: key(scale: 2)) == nil)
        precondition(cache.image(for: key(scale: 1)) === halfBudget)
        precondition(cache.image(for: key(scale: 3)) === image)
        cache.insert(UIImage(bytesPerRow: row, height: 145), for: key(scale: 4))
        cache.insert(UIImage(bytesPerRow: 0), for: key(scale: 5))
        precondition(cache.image(for: key(scale: 4)) == nil && cache.image(for: key(scale: 5)) == nil)
        precondition(cache.image(for: key(scale: 1)) === halfBudget)
        precondition(cache.image(for: key(scale: 3)) === image)
    }

    private static func checkOverlaySelection() {
        let cache = ReaderOverlayCache()
        let model = AnnotationModel()
        model.isEditing = false
        func render(lifted: Set<Int64> = []) -> UIImage {
            model.overlayImage(frame: frame, size: size, scale: 2, editorShown: false,
                               liftedStampIDs: lifted, cache: cache)!
        }
        let original = render()
        precondition(render() === original)
        let stamp = model.marks[2]
        model.placeStamps([stamp], delta: CGPoint(x: 10, y: 0), copying: false, layerID: 2, page: 0)
        let moved = render()
        precondition(moved !== original && render() === moved)
        precondition(moved.contents.flatMap(\.marks).contains { $0.id == stamp.id && $0.x == 10 })

        // Both entry points must bypass a warm cache, including before a live
        // editor is visible. Once bypass ends, the original entry can be reused.
        model.isEditing = true
        precondition(render() !== moved)
        let edited = model.overlayImage(frame: frame, size: size, scale: 2, editorShown: true,
                                        liftedStampIDs: [3], cache: cache)
        precondition(edited == nil)
        model.isEditing = false
        precondition(render(lifted: [3]) !== moved)
        precondition(render() === moved)

        let raster = DrawingKey(layerID: 2, page: 0)
        cache.removeAll()
        model.imageData[raster] = Data([42])
        let pending = render()
        precondition(model.decoding.contains(raster) && pending.contents.compactMap(\.image).isEmpty)
        precondition(render() !== pending)
        // Deliver test pixels at the same revision to distinguish bypass from a
        // revision miss. Real decode completion can also increment the revision.
        model.decodedImages[raster] = 42
        let decoded = render()
        precondition(decoded !== pending && decoded.contents.compactMap(\.image) == [42])
        precondition(render() !== decoded)

        model.imageData[raster] = nil
        model.decodedImages[raster] = nil
        model.marks[2].content = "img.synthetic"
        let custom = render()
        precondition(render() !== custom)
        model.marks[2].content = "stock"
        let stock = render()
        precondition(render() === stock)
    }
}
