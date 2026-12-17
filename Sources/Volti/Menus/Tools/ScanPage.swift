import Foundation

struct ScanAdjustments: Equatable, Sendable {
    var enhanced = false
    var saturation = 1.0
    var contrast = 1.0
    var brightness = 0.0
}

/// Clockwise from top left, in normalized display coordinates.
struct ScanCorners: Equatable, Sendable {
    private(set) var points: [CGPoint] = [
        .zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)
    ]

    init() {}

    // A detected rectangle must be validated as a whole. Replacing one
    // corner at a time can reject a valid vertex against the old diagonals.
    init?(points: [CGPoint]) {
        guard points.count == 4, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let next = points.map { CGPoint(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }
        // Keep a convex, non-degenerate quadrilateral for CIPerspectiveCorrection.
        for i in 0..<4 {
            let a = next[i], b = next[(i + 1) % 4], c = next[(i + 2) % 4]
            guard (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.002 else { return nil }
        }
        self.points = next
    }

    mutating func move(_ index: Int, to location: CGPoint) {
        guard points.indices.contains(index) else { return }
        var next = points
        next[index] = location
        if let valid = ScanCorners(points: next) { self = valid }
    }

    mutating func rotateClockwise() {
        points = [3, 0, 1, 2].map { CGPoint(x: 1 - points[$0].y, y: points[$0].x) }
    }
}

struct ScanPage: Identifiable, Sendable {
    let id = UUID()
    let original: Data
    var adjustments = ScanAdjustments()
    var corners = ScanCorners()
    private(set) var turns = 0

    mutating func rotate(clockwise: Bool) {
        for _ in 0..<(clockwise ? 1 : 3) {
            turns = (turns + 1) % 4
            corners.rotateClockwise()
        }
    }

    static func filename(_ input: String) -> String? {
        var name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".pdf") {
            name.removeLast(4)
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              !name.contains(where: \.isNewline), name.utf8.count <= 251 else { return nil }
        return name
    }
}
