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

    /// Clamps to the page and keeps both sides above the minimum.
    static func normalised(_ rect: CGRect) -> CGRect {
        let width = min(1, max(minimumSide, rect.width)), height = min(1, max(minimumSide, rect.height))
        return CGRect(x: min(1 - width, max(0, rect.minX)), y: min(1 - height, max(0, rect.minY)), width: width, height: height)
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
struct PageAdjustments: Equatable {
    var crops: [Int: CGRect] = [:]
    var angles: [Int: Double] = [:]
    var splits: [Int: Double] = [:]

    static let maximumAngle = 5.0
    static let splitRange = 0.15...0.85

    var isEmpty: Bool { crops.isEmpty && angles.isEmpty && splits.isEmpty }

    mutating func reset(page: Int) {
        crops[page] = nil
        angles[page] = nil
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

    mutating func zoom(page: Int, from rect: CGRect, factor: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        let scale = max(PageCrop.minimumSide / min(rect.width, rect.height), min(1 / max(rect.width, rect.height), 1 / factor))
        let width = rect.width * scale, height = rect.height * scale
        crops[page] = PageCrop.normalised(CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2,
                                                width: width, height: height))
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
