import CoreGraphics

struct ViewingOptions: Equatable, Sendable {
    var displayMode: DisplayMode = .standard
    var landscapeScroll = true
    var twoUp = false
    var halfPageTurns = false
    var sepia = false
    var pageTransition: PageTransition = .slide
    var flipBetweenScores = true
}

struct ReadingPosition: Equatable, Sendable {
    var page: Int
    var half = false
}

struct PagingRules: Sendable {
    let pageCount: Int
    let isTwoUp: Bool
    let isHalfPage: Bool

    func spreadPages(at position: ReadingPosition) -> [Int] {
        if isTwoUp { return [position.page, position.page + 1].filter { $0 < pageCount } }
        if isHalfPage && position.half { return [position.page, position.page + 1].filter { $0 < pageCount } }
        return [position.page]
    }

    func next(after position: ReadingPosition) -> ReadingPosition? {
        if isTwoUp { return position.page + 2 < pageCount ? ReadingPosition(page: position.page + 2) : nil }
        if isHalfPage {
            if position.half { return ReadingPosition(page: position.page + 1) }
            return position.page + 1 < pageCount ? ReadingPosition(page: position.page, half: true) : nil
        }
        return position.page + 1 < pageCount ? ReadingPosition(page: position.page + 1) : nil
    }

    func previous(before position: ReadingPosition) -> ReadingPosition? {
        if isTwoUp {
            if position.page <= 0 { return nil }
            return ReadingPosition(page: max(0, position.page - 2))
        }
        if isHalfPage {
            if position.half { return ReadingPosition(page: position.page) }
            return position.page > 0 ? ReadingPosition(page: position.page - 1, half: true) : nil
        }
        return position.page > 0 ? ReadingPosition(page: position.page - 1) : nil
    }
}
