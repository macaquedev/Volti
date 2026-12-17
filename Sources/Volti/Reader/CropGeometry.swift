import Foundation

/// A page's visible region, as fractions of the whole page with the origin at the top left.
/// The PDF is never rewritten; ink stays in whole-page coordinates.
struct PageCrop: Codable {
    var scoreID: Int64
    var page: Int
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var angle: Double = 0
    var split: Double?

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

extension PageCrop {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    static let minimumSide: CGFloat = 0.1

    static func isFull(_ rect: CGRect) -> Bool {
        abs(rect.minX) < 0.001 && abs(rect.minY) < 0.001 && abs(rect.width - 1) < 0.001 && abs(rect.height - 1) < 0.001
    }

    /// The unrotated paper's frame in top-left display space. The visible window
    /// may straddle a paper edge. Never intersect it with the page or rescale it.
    static func paper(in window: CGRect, showing crop: CGRect) -> CGRect {
        let width = window.width / crop.width, height = window.height / crop.height
        return CGRect(x: window.minX - crop.minX * width, y: window.minY - crop.minY * height,
                      width: width, height: height)
    }

    static func moved(_ crop: CGRect, by offset: CGSize, in window: CGSize) -> CGRect {
        crop.offsetBy(dx: -offset.width * crop.width / window.width,
                      dy: -offset.height * crop.height / window.height)
    }
}

/// Measure scale from the end of the initial 8-point recognition threshold.
/// Keep that origin fixed even if the fingers subsequently reverse direction.
struct CropPinch {
    let start: CGFloat
    private var origin: CGFloat?

    init(start: CGFloat) { self.start = start }

    mutating func scale(at span: CGFloat) -> CGFloat? {
        guard start > 0, span > 0 else { return nil }
        if origin == nil {
            let threshold: CGFloat = 8
            guard abs(span - start) >= threshold else { return nil }
            origin = start + (span > start ? threshold : -threshold)
        }
        return origin.map { span / $0 }
    }
}

/// Crop uses a fixed portrait window. The paper, not the window, moves and scales.
/// Store the result in the same fractional coordinates used by the reader and ink.
struct CropViewport {
    let window: CGRect
    let landscapeHeight: CGFloat

    init(screen: CGSize) {
        let short = max(1, min(screen.width, screen.height))
        let long = max(32, max(screen.width, screen.height))
        let available = CGSize(width: max(1, screen.width - 80), height: max(1, screen.height - 213))
        let fit = available.fittingPage(aspect: short / (long - 28))
        window = CGRect(x: (screen.width - fit.width) / 2, y: (screen.height - fit.height + 7) / 2,
                        width: fit.width, height: fit.height)
        landscapeHeight = min(fit.height, (fit.width * max(1, short - 32) / long).rounded())
    }

    /// Top-align the full sheet. The unused strip of the portrait window is paper.
    func reset(aspect: CGFloat) -> CGRect {
        let paper = window.size.fittingPage(aspect: aspect)
        let width = window.width / paper.width
        return CGRect(x: (1 - width) / 2, y: 0, width: width, height: window.height / paper.height)
    }

    /// A pinch scales around the full sheet's reset center, including its
    /// bottom padding. This point moves with the sheet when it is panned.
    func pinchAnchor(in region: CGRect, aspect: CGFloat) -> CGPoint {
        let base = reset(aspect: aspect)
        return CGPoint(x: (base.midX - region.minX) / region.width,
                       y: (base.midY - region.minY) / region.height)
    }

    /// Bounds in normalized top-left coordinates of the dark pixels in a gray sample.
    static func contentBounds(_ pixels: [UInt8], width: Int, height: Int) -> CGRect? {
        guard width > 0, height > 0, pixels.count / width >= height else { return nil }
        let threshold: UInt8 = 175
        // Locate the first and last rows with ink, then scan only the margins
        // of the intervening rows. Ink inside the current bounds cannot expand them.
        let sample = pixels.prefix(width * height)
        guard let first = sample.firstIndex(where: { $0 < threshold }),
              let last = sample.lastIndex(where: { $0 < threshold }) else { return nil }
        let minY = first / width, maxY = last / width
        var minX = min(first % width, last % width)
        var maxX = max(first % width, last % width)
        for y in minY...maxY {
            if minX == 0 && maxX == width - 1 { break }
            let start = y * width
            for x in 0..<minX where pixels[start + x] < threshold {
                minX = x
                break
            }
            for x in stride(from: width - 1, to: maxX, by: -1) where pixels[start + x] < threshold {
                maxX = x
                break
            }
        }
        return CGRect(
            x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
            width: CGFloat(maxX - minX + 1) / CGFloat(width), height: CGFloat(maxY - minY + 1) / CGFloat(height))
    }

    /// Fit both dimensions uniformly. For short passages leave more of the
    /// spare space below the music, as on a page with just one line of text.
    func automatic(content: CGRect, aspect: CGFloat) -> CGRect {
        let base = reset(aspect: aspect)
        let margin = base.width * 0.008
        let padded = content.insetBy(dx: -margin, dy: -margin * aspect)
        let fraction = min(1, max(padded.width / base.width, padded.height / base.height, PageCrop.minimumSide))
        let width = base.width * fraction, height = base.height * fraction
        let spare = max(0, height - padded.height)
        return CGRect(x: content.midX - width / 2, y: padded.minY - spare * 0.17, width: width, height: height)
    }

    // The scale scrolls under a fixed pointer. Repeated strokes can move
    // the zero mark completely outside the ruler.
    static let rulerScale: CGFloat = 100

    static func rulerAngle(from start: Double, translation: CGFloat, settled: Bool) -> Double {
        let angle = start - Double(translation / rulerScale)
        return settled ? (angle * 10).rounded() / 10 : angle
    }

    static func rulerMarker(angle: Double, width: CGFloat) -> CGFloat {
        width / 2 - CGFloat(angle) * rulerScale
    }
}

/// The Properties slider changes the visible area without creating per-page crop records.
enum MarginZoom {
    static let range = 1.0...1.5

    static func clamped(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : range.lowerBound
    }

    static func dragged(from value: Double, translation: CGFloat, travel: CGFloat) -> Double {
        guard travel > 0 else { return clamped(value) }
        return clamped(value + Double(translation / travel) * (range.upperBound - range.lowerBound))
    }

    static func fraction(_ value: Double) -> Double {
        (clamped(value) - range.lowerBound) / (range.upperBound - range.lowerBound)
    }
}

/// Per-page non-destructive adjustments, keyed by physical page. Angles are degrees, clockwise;
/// a split is the fraction of the page height where the top half ends.
struct PageAdjustments: Equatable, Codable {
    var crops: [Int: CGRect] = [:]
    var angles: [Int: Double] = [:]
    var splits: [Int: Double] = [:]

    static let maximumAngle = 20.0
    static let splitRange = 0.15...0.85

    var isEmpty: Bool { crops.isEmpty && angles.isEmpty && splits.isEmpty }

    mutating func uncrop(_ page: Int) {
        crops[page] = nil
        angles[page] = nil
    }

    mutating func reset(page: Int) {
        uncrop(page)
        splits[page] = nil
    }
}

extension PageAdjustments {
    init(rows: [PageCrop]) {
        self.init()
        for row in rows {
            if !PageCrop.isFull(row.rect) { crops[row.page] = row.rect }
            if row.angle != 0 { angles[row.page] = row.angle }
            if let split = row.split { splits[row.page] = split }
        }
    }

    private func manualCrop(_ page: Int) -> CGRect? {
        guard let rect = crops[page], !PageCrop.isFull(rect) else { return nil }
        return rect
    }

    func visibleCrop(_ page: Int, marginZoom: Double) -> CGRect {
        if let manual = manualCrop(page) { return manual }
        let inset = CGFloat(1 - 1 / MarginZoom.clamped(marginZoom)) / 2
        return PageCrop.full.insetBy(dx: inset, dy: inset)
    }

    func regions(_ page: Int, marginZoom: Double) -> [CGRect] {
        let crop = visibleCrop(page, marginZoom: marginZoom)
        guard let split = splits[page] else { return [crop] }
        let minimum = PageCrop.minimumSide / 2
        let lower = crop.minY + minimum, upper = crop.maxY - minimum
        if manualCrop(page) != nil && (split < lower || split > upper) { return [crop] }
        // Keep both halves reachable if an automatic inset would hide the split.
        // Only adjust the displayed divider, preserving the stored page coordinates.
        let divider = max(lower, min(upper, CGFloat(split)))
        let halves = crop.divided(atDistance: divider - crop.minY, from: .minYEdge)
        return [halves.slice, halves.remainder]
    }

    func isCropped(_ page: Int) -> Bool {
        manualCrop(page) != nil || abs(angles[page] ?? 0) >= 0.001
    }

    mutating func setAngle(_ angle: Double, page: Int) {
        angles[page] = abs(angle) < 0.001 ? nil : min(Self.maximumAngle, max(-Self.maximumAngle, angle))
    }

    mutating func zoom(page: Int, from rect: CGRect, factor: CGFloat, anchor: CGPoint = CGPoint(x: 0.5, y: 0.5)) {
        guard factor.isFinite, factor > 0 else { return }
        // Keep the anchor fixed, even when it lies over blank paper.
        let side = min(rect.width, rect.height)
        let scale = max(PageCrop.minimumSide / side, min(2 / side, 1 / factor))
        let width = rect.width * scale, height = rect.height * scale
        crops[page] = CGRect(x: rect.minX + (rect.width - width) * anchor.x,
                             y: rect.minY + (rect.height - height) * anchor.y, width: width, height: height)
    }

    mutating func copyCrop(from page: Int, count: Int) {
        for target in 0..<count where !isCropped(target) {
            crops[target] = crops[page]
            angles[target] = angles[page]
        }
    }

    mutating func uncropAll() {
        crops.removeAll()
        angles.removeAll()
    }
}

/// What one reader page shows: a region of a physical page, in that page's rotated space.
struct PageFrame: Equatable {
    var physical: Int
    var region: CGRect
    var angle: Double
    var aspect: CGFloat
    var isSplit: Bool

    /// Maps a point in page-space fractions to fractions of `region`.
    func viewPoint(x: Double, y: Double) -> CGPoint {
        let rotated = Self.rotate(CGPoint(x: x, y: y), degrees: angle, aspect: aspect)
        return CGPoint(x: (rotated.x - region.minX) / region.width, y: (rotated.y - region.minY) / region.height)
    }

    /// Whether a marker stored against a physical page belongs on this reader page.
    func shows(page: Int, x: Double, y: Double) -> Bool {
        page == physical && (!isSplit || contains(x: x, y: y))
    }

    func contains(x: Double, y: Double) -> Bool {
        let rotated = Self.rotate(CGPoint(x: x, y: y), degrees: angle, aspect: aspect)
        return region.contains(rotated)
    }

    /// Rotates a fractional page point about the page centre, in pixel space so the turn is rigid.
    static func rotate(_ point: CGPoint, degrees: Double, aspect: CGFloat) -> CGPoint {
        guard degrees != 0 else { return point }
        let radians = degrees * .pi / 180
        let dx = (point.x - 0.5) * aspect, dy = point.y - 0.5
        let x = dx * cos(radians) - dy * sin(radians), y = dx * sin(radians) + dy * cos(radians)
        return CGPoint(x: x / aspect + 0.5, y: y + 0.5)
    }
}
