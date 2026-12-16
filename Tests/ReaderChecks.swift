import Foundation

@main
struct ReaderChecks {
    static func main() {
        checkPageNumbers()
        checkSeekBar()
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
        precondition(TapZone(fraction: 0.5) == .centre)
        precondition(TapZone(fraction: 0.32, performance: true) == .left)
        precondition(TapZone(fraction: 1.0 / 3, performance: true) == .right)
        precondition(TapZone(fraction: 0.5, performance: true) == .right)
        let standard = SpreadLayout(container: portrait, options: .init(displayMode: .standard), isHalfStep: false)
        let fit = SpreadLayout(container: portrait, options: .init(displayMode: .bestFit), isHalfStep: false)
        let zoomed = SpreadLayout(container: portrait, options: .init(displayMode: .zoomed), isHalfStep: false)
        for layout in [standard, fit, zoomed] {
            let withToolbar = SpreadLayout(container: CGSize(width: 1024, height: 1280),
                                           options: layout.options, isHalfStep: false, viewport: portrait)
            for (aspect, width, height) in [(595.0 / 842, 945.9, 1338.56), (0.5, 669.28, 1338.56),
                                            (1.4, 1024, 731.43), (1.0, 1024, 1024)] {
                let page = layout.geometry(aspects: [aspect]).frames[0]
                precondition(abs(page.width - width) < 0.1 && abs(page.height - height) < 0.1)
                precondition(page.midX == portrait.width / 2 && page.minY == 0)
                precondition(page == withToolbar.geometry(aspects: [aspect]).frames[0])
            }
        }
        let scoreFrame = fit.geometry(aspects: [612.0 / 800]).frames[0]
        precondition(scoreFrame.minX == 0 && scoreFrame.width == portrait.width)
        precondition(abs(scoreFrame.height - 1338.56) < 0.01)
        let narrow = CGSize(width: 820, height: 1180)
        let wide = SpreadLayout(container: narrow, options: zoomed.options, isHalfStep: false).geometry(aspects: [0.9])
        precondition(wide.offset.x > 0 && wide.offset.x * 2 == wide.content.width - narrow.width)
        precondition(fit.geometry(aspects: [1.4]) == zoomed.geometry(aspects: [1.4]))
        let singleStep = SpreadLayout(container: landscape, options: .init(twoUp: true, pageAdvance: .singlePage),
                                      isHalfStep: false)
        let pair = singleStep.geometry(aspects: [0.66, 0.72])
        precondition(pair.frames.allSatisfy { $0.maxY <= landscape.height })
        for count in 1...50 {
            let rules = singleStep.rules(pageCount: count)
            for page in 0..<count {
                let position = ReadingPosition(page: page)
                precondition(rules.spreadPages(at: position) == Array(page..<min(page + 2, count)))
                precondition(rules.next(after: position)?.page == (page + 1 < count ? page + 1 : nil))
                precondition(rules.previous(before: position)?.page == (page > 0 ? page - 1 : nil))
            }
        }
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

    static func checkPageNumbers() {
        for (first, preview, labels) in [
            (1, 0, ["1", "2", "3", "4"]),
            (37, 0, ["37", "38", "39", "40"]),
            (0, 1, ["i", "1", "2", "3"]),
            (-1, 2, ["i", "ii", "1", "2"]),
            (-20, 0, ["i", "ii", "iii", "iv"]),
        ] {
            let pages = PageNumbering(first: first, count: labels.count)
            precondition(pages.previewPage == preview && pages.lastLabel == labels.last)
            precondition(labels.indices.map(pages.label) == labels)
            let offset = PageNumbering.offset(count: labels.count) { labels[$0] }
            let imported = PageNumbering(first: offset, count: labels.count)
            precondition(labels.indices.map(imported.label) == labels)
        }
        precondition(PageNumbering(first: -100, count: 120).label(98) == "xcix")
        precondition(PageNumbering.offset(count: 3) { ["i", "A", "1"][$0] } == nil)
        precondition(PageNumbering.offset(count: 3) { ["3", "4a", "5"][$0] } == nil)
        precondition(PageNumbering.offset(count: 1) { _ in "1" } == nil)
        precondition(PageNumbering(count: 0).lastLabel == "1")
        print("PASS: printed numbers, front matter, preview position and PDF labels")
    }

    static func checkSeekBar() {
        // Measured on a 1024 pt iPad. Dot centres are in native pixels.
        for (count, markers, firstX) in [(4, 4, 879), (7, 7, 747), (10, 10, 615),
                                        (28, 28, 41), (42, 40, 41), (396, 40, 41)] {
            let layout = SeekBarLayout(width: 1024, pages: count)
            precondition(layout.markers == markers && layout.markerX(0) * 2 == CGFloat(firstX))
            precondition(layout.markerX(markers - 1) * 2 == CGFloat(2048 - firstX))
        }
        for width: CGFloat in [320, 768, 1024, 1366] {
            for count in 2...396 {
                let layout = SeekBarLayout(width: width, pages: count)
                precondition(layout.page(at: -50) == 0 && layout.page(at: width + 50) == count - 1)
                for page in 0..<count {
                    precondition(layout.page(at: layout.thumbX(page)) == page)
                    if layout.markers == count { precondition(layout.markerX(page) == layout.thumbX(page)) }
                }
            }
        }
        print("PASS: seek bar marker positions, endpoints and page selection")
    }
}
