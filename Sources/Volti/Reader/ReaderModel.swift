import Foundation
import Observation

@MainActor
@Observable
final class ReaderModel {
    let score: Score
    let renderer: PageRenderer?
    private(set) var currentPage: Int
    var isOverlayVisible = false
    var isShowingFaceSettings = false

    @ObservationIgnored var pageSaver: PageSaver?
    @ObservationIgnored var jump: (Int) -> Void = { _ in }
    @ObservationIgnored var turn: (TurnDirection) -> Void = { _ in }
    @ObservationIgnored var reclaimKeyboardFocus: () -> Void = {}
    @ObservationIgnored var onPageChange: (Int) -> Void = { _ in }

    init(score: Score, url: URL) {
        self.score = score
        renderer = PageRenderer(url: url)
        currentPage = min(score.lastPage, max(0, (renderer?.pageCount ?? 1) - 1))
    }

    var pageCount: Int { renderer?.pageCount ?? 0 }

    func pageDidChange(to page: Int) {
        guard page != currentPage else { return }
        currentPage = page
        onPageChange(page)
    }
}
