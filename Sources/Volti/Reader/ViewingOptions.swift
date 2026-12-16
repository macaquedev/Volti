import Foundation

enum TapZone {
    case left, centre, right

    static let leftEdge: CGFloat = 0.3
    static let rightEdge: CGFloat = 0.72

    init(fraction: CGFloat, performance: Bool = false) {
        if performance {
            self = fraction < 1.0 / 3 ? .left : .right
            return
        }
        if fraction < Self.leftEdge { self = .left }
        else if fraction >= Self.rightEdge { self = .right }
        else { self = .centre }
    }
}

struct ViewingOptions: Equatable, Sendable {
    var displayMode: DisplayMode = .bestFit
    var landscapeScroll = true
    var twoUp = false
    var pageAdvance: PageAdvance = .visiblePages
    var halfPageTurns = false
    var performanceMode = false
    var sepia = false
    var pageTransition: PageTransition = .curl
    var flipBetweenScores = true
    var largeLinks = false
    var contextualMenus = true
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
