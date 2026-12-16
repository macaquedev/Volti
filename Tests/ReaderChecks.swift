import Foundation

@main
struct ReaderChecks {
    static func main() {
        let order = SearchCategory.ordered("tags,invalid,scores,tags")
        precondition(order.prefix(2) == [.tags, .scores])
        precondition(Set(order) == Set(SearchCategory.allCases) && order.count == SearchCategory.allCases.count)
        struct Piece: Identifiable { let id: Int }
        let pieces = [1, 2, 1, 1, 3].map(Piece.init)
        let repeatEntry = PlaybackQueue(pieces, playing: pieces[2], at: 2)
        precondition(repeatEntry.moved(by: -1)?.current?.id == 2)
        precondition(repeatEntry.moved(by: 1)?.moved(by: 1)?.current?.id == 3)
        precondition(repeatEntry.moved(by: 2)?.moved(by: 1) == nil)
        precondition(repeatEntry.moved(by: -2)?.moved(by: -1) == nil)
        precondition(PlaybackQueue(pieces, playing: pieces[4], at: 0).index == 4)
        precondition(PlaybackQueue([], playing: pieces[0]).index == nil)
        let portrait = CGSize(width: 1024, height: 1366)
        let landscape = CGSize(width: 1366, height: 1024)
        let start = ReadingPosition(page: 0)
        for count in 1...50 {
            for (size, twoUp, half, expectedSteps) in [
                (portrait, false, false, count),
                (portrait, true, true, count * 2 - 1),
                (landscape, true, true, (count + 1) / 2),
                (landscape, false, true, count)
            ] {
                let options = ViewingOptions(twoUp: twoUp, halfPageTurns: half)
                let layout = SpreadLayout(container: size, options: options, isHalfStep: false)
                let rules = layout.rules(pageCount: count)
                precondition(rules.previous(before: start) == nil)
                precondition(rules.normalized(.init(page: count, half: true)) == .init(page: count - 1))
                var cursor = start
                var seen = Set<Int>()
                for step in 1...expectedSteps {
                    let pages = rules.spreadPages(at: cursor)
                    seen.formUnion(pages)
                    let spread = SpreadLayout(container: size, options: options, isHalfStep: cursor.half)
                    let geometry = spread.geometry(aspects: pages.map { _ in 0.7 })
                    precondition(geometry.frames.count == pages.count)
                    precondition((geometry.divider != nil) == cursor.half)
                    let next = rules.next(after: cursor)
                    precondition((next == nil) == (step == expectedSteps))
                    if let next {
                        precondition(rules.previous(before: next) == cursor)
                        cursor = next
                    }
                }
                precondition(seen == Set(0..<count))
            }
        }
        let spread = SpreadLayout(container: landscape, options: .init(twoUp: true), isHalfStep: false)
        precondition(spread.rules(pageCount: 3).previous(before: .init(page: 1)) == start)
        let box = CGSize(width: 100, height: 200)
        precondition(box.fittingPage(aspect: 2) == CGSize(width: 100, height: 50))
        precondition(box.fittingPage(aspect: 0.25) == CGSize(width: 50, height: 200))
        precondition(box.fittingPage(aspect: 0) == .zero)
        print("Reader geometry and paging passed for 200 document layouts")
    }
}
