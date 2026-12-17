import Foundation

/// Sizes are in points. The 52 white keys run from A0 through C8.
struct PianoLayout: Equatable {
    static let heightKey = "piano.height"
    static let defaultHeight = 302.0
    static let heights = 187.0...417.0
    static let zoomSteps = -2...2
    static let pitches = 392...500
    static let stripHeight: CGFloat = 44
    static let whiteKeys = 0..<52
    private static let whiteOffsets = [0, 2, 3, 5, 7, 8, 10]

    let width: CGFloat
    let whiteWidth: CGFloat
    let whiteHeight: CGFloat
    let blackHeight: CGFloat
    let blackWidth: CGFloat
    let scroll: CGFloat

    static func dockedHeight(_ value: Double) -> CGFloat {
        guard value.isFinite else { return defaultHeight }
        return min(heights.upperBound, max(heights.lowerBound, value))
    }

    init(width: CGFloat, height: CGFloat, zoom: Int, names: Bool, position: CGFloat) {
        self.width = width
        let keyArea = Self.dockedHeight(height) - Self.stripHeight - 25.5
        let scale = 1 + CGFloat(min(Self.zoomSteps.upperBound, max(Self.zoomSteps.lowerBound, zoom))) / 10
        whiteWidth = max(width / CGFloat(Self.whiteKeys.count), (keyArea / 4.5).rounded() * scale)
        whiteHeight = keyArea - (names ? 29 : 0)
        blackHeight = (whiteHeight * 0.66 - 10).rounded()
        blackWidth = (whiteWidth * 0.55).rounded()
        scroll = (whiteWidth * CGFloat(Self.whiteKeys.count) - width) * min(1, max(0, position))
    }

    func centre(_ index: Int) -> CGFloat {
        (CGFloat(index) + 0.5) * whiteWidth - scroll
    }

    func blackCentre(after index: Int) -> CGFloat? {
        guard index < Self.whiteKeys.upperBound - 1 else { return nil }
        let boundary = centre(index) + whiteWidth / 2
        switch index % 7 {
        case 2, 5: return boundary - whiteWidth * 0.05 // C, F
        case 0, 3: return boundary + whiteWidth * 0.05 // A, D
        case 6: return boundary                       // G
        default: return nil                           // B, E
        }
    }

    static func whiteNote(_ index: Int) -> Int {
        21 + index / 7 * 12 + whiteOffsets[index % 7]
    }

    static func label(_ note: Int, spoken: Bool = false) -> String {
        let pitch = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][note % 12]
        let name = spoken ? pitch.replacingOccurrences(of: "♯", with: " sharp") + " " : pitch
        return "\(name)\(note / 12 - 1)"
    }

    func thumbWidth(in track: CGFloat) -> CGFloat {
        guard track > 0, width > 0 else { return 0 }
        let fraction = width / (whiteWidth * CGFloat(Self.whiteKeys.count))
        return min(track, 30 + max(0, track - 30) * fraction)
    }

    func position(at x: CGFloat, in track: CGFloat) -> CGFloat {
        let thumb = thumbWidth(in: track)
        guard thumb > 0, track > thumb else { return 0.5 }
        return min(1, max(0, (x - thumb / 2) / (track - thumb)))
    }

    static func tuningCents(at pitch: Int) -> Float {
        guard pitches.contains(pitch) else { return 0 }
        return Float(1200 * log2(Double(pitch) / 440))
    }
}
