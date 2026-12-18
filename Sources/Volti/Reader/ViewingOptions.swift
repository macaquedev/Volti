import Foundation

enum TapZone {
    case left, centre, right

    static let leftEdge: CGFloat = 0.3
    static let rightEdge: CGFloat = 1 - leftEdge

    init(fraction: CGFloat, performance: Bool = false) {
        if performance {
            self = fraction < 1.0 / 3 ? .left : .right
            return
        }
        if fraction <= Self.leftEdge { self = .left }
        else if fraction >= Self.rightEdge { self = .right }
        else { self = .centre }
    }
}

enum LinkSize: Int, CaseIterable, Sendable {
    case small, medium, large, extraLarge

    static func current(rawValue: Int?, legacyLarge: Bool) -> Self {
        rawValue.flatMap(Self.init(rawValue:)) ?? (legacyLarge ? .large : .medium)
    }

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra large"
        }
    }

    /// Diameters measured in the Link/Button Size card, excluding the stroke.
    var previewDiameter: CGFloat {
        switch self {
        case .small: 69
        case .medium: 83
        case .large: 99
        case .extraLarge: 113
        }
    }

    /// At 1024 pt, saved links and buttons both match their size preview
    /// with a one-point outline on each side.
    func diameter(forPageWidth width: CGFloat) -> CGFloat {
        let reference = Self.medium.previewDiameter + 2
        let medium = min(88, max(34, width * reference / 1024))
        return medium * (previewDiameter + 2) / reference
    }

    var placementDiameter: CGFloat {
        40 * previewDiameter / Self.medium.previewDiameter
    }
}

struct ViewingOptions: Equatable, Sendable {
    var displayMode: DisplayMode = .bestFit
    var landscapeScroll = true
    var twoUp = false
    var pageAdvance: PageAdvance = .visiblePages
    var halfPageTurns = false
    var showTurnIndicators = false
    var performanceMode = false
    var rightToLeft = false
    var pageTransition: PageTransition = .curl
    var flipBetweenScores = true
    var linkSize: LinkSize = .medium
    var contextualMenus = true

    static func fitsBelowControls(bestFit: Bool, halfPageTurns: Bool, in size: CGSize) -> Bool {
        bestFit && !halfPageTurns && size.width <= size.height
    }

    /// Only physical horizontal inputs depend on reading direction. Logical
    /// next/previous commands still use the same paging and score order.
    func tapZone(at fraction: CGFloat, tapEnabled: Bool = true, zoomed: Bool = false) -> TapZone {
        if performanceMode { return TapZone(fraction: rightToLeft ? 1 - fraction : fraction, performance: true) }
        guard tapEnabled, !zoomed else { return .centre }
        // Mirror the resolved zone so subtraction cannot change a boundary tap.
        let zone = TapZone(fraction: fraction)
        guard rightToLeft else { return zone }
        switch zone {
        case .left: return .right
        case .right: return .left
        case .centre: return .centre
        }
    }

    /// Resolve a single-finger drag on a fitting portrait sheet. Return nil for a tap.
    func fingerTurn(startFraction: CGFloat, translation: CGSize, duration: TimeInterval) -> TurnDirection? {
        let horizontal = abs(translation.width) > abs(translation.height)
        let motion = horizontal ? horizontalOffset(translation.width) : translation.height
        let distance = abs(motion)
        guard distance >= 35, distance >= 60 * duration else { return nil }

        // Slow drags from the margins use the starting side. Flicks and central
        // drags follow the dominant axis. Both cutoffs are approximate iPad measurements.
        if distance < 500 * duration {
            if startFraction <= 0.285 { return horizontalTurn(.previous) }
            if startFraction >= 0.715 { return horizontalTurn(.next) }
        }
        return motion < 0 ? .next : .previous
    }

    /// Stack lifts the earlier sheet. Slide carries both sheets across the same edge.
    func pageOffsets(for turn: TurnDirection, width: CGFloat) -> (outgoing: CGFloat, incoming: CGFloat) {
        let earlier = horizontalOffset(-width)
        let later: CGFloat = pageTransition == .slide ? -earlier : 0
        return turn == .next ? (earlier, later) : (later, earlier)
    }

    func horizontalOffset(_ x: CGFloat) -> CGFloat {
        rightToLeft ? -x : x
    }

    func horizontalTurn(_ direction: TurnDirection) -> TurnDirection {
        rightToLeft ? direction.flipped : direction
    }
}

struct ReadingPosition: Equatable, Sendable {
    var page: Int
    var half = false
}

struct PagingRules: Sendable {
    let pageCount: Int
    let isTwoUp: Bool
    let isHalfPage: Bool

    var pageAdvance: PageAdvance = .visiblePages

    private var step: Int { isTwoUp && pageAdvance == .visiblePages ? 2 : 1 }

    func normalized(_ position: ReadingPosition) -> ReadingPosition {
        let page = max(0, min(pageCount - 1, position.page))
        return ReadingPosition(page: page, half: isHalfPage && position.half && page + 1 < pageCount)
    }

    func spreadPages(at position: ReadingPosition) -> [Int] {
        let pair = isTwoUp || (isHalfPage && position.half)
        return pair && position.page + 1 < pageCount ? [position.page, position.page + 1] : [position.page]
    }

    func next(after position: ReadingPosition) -> ReadingPosition? {
        let next = position.page + step
        guard next < pageCount else { return nil }
        if isHalfPage && !position.half { return ReadingPosition(page: position.page, half: true) }
        return ReadingPosition(page: next)
    }

    func previous(before position: ReadingPosition) -> ReadingPosition? {
        if isHalfPage && position.half { return ReadingPosition(page: position.page) }
        guard position.page > 0 else { return nil }
        return ReadingPosition(page: max(0, position.page - step), half: isHalfPage)
    }
}
