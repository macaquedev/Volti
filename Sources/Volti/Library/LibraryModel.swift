import Foundation
import GRDB
import Observation

@MainActor
@Observable
final class LibraryModel {
    private(set) var scores: [Score] = [] { didSet { rebuildDerived() } }
    private(set) var scoresByTitle: [Score] = []
    private(set) var scoresByID: [Int64: Score] = [:]
    private(set) var setlists: [Setlist] = []
    private(set) var setlistItems: [SetlistItem] = []
    private(set) var bookmarks: [PageBookmark] = []
    private(set) var hasLoaded = false

    func score(id: Int64?) -> Score? { id.flatMap { scoresByID[$0] } }

    func items(in setlistID: Int64?) -> [SetlistItem] {
        setlistItems.filter { $0.setlistID == setlistID }.sorted { $0.position < $1.position }
    }

    func scores(in setlistID: Int64?) -> [Score] {
        items(in: setlistID).compactMap { score(id: $0.scoreID) }
    }

    func bookmarks(for scoreID: Int64?) -> [PageBookmark] {
        bookmarks.filter { $0.scoreID == scoreID }.sorted { $0.startPage < $1.startPage }
    }

    func observe(_ dbQueue: DatabaseQueue) async {
        let observation = ValueObservation.tracking { db in
            Snapshot(
                scores: try Score.fetchAll(db),
                setlists: try Setlist.order(Column("position")).fetchAll(db),
                items: try SetlistItem.fetchAll(db),
                bookmarks: try PageBookmark.fetchAll(db))
        }
        do {
            for try await snapshot in observation.values(in: dbQueue) {
                if snapshot.scores != scores { scores = snapshot.scores }
                if snapshot.setlists != setlists { setlists = snapshot.setlists }
                if snapshot.items != setlistItems { setlistItems = snapshot.items }
                if snapshot.bookmarks != bookmarks { bookmarks = snapshot.bookmarks }
                hasLoaded = true
            }
        } catch {}
    }

    private func rebuildDerived() {
        scoresByID = Dictionary(scores.compactMap { score in score.id.map { ($0, score) } }, uniquingKeysWith: { first, _ in first })
        scoresByTitle = scores
            .map { (key: $0.sortableTitle, score: $0) }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map(\.score)
    }

    private struct Snapshot: Sendable {
        let scores: [Score]
        let setlists: [Setlist]
        let items: [SetlistItem]
        let bookmarks: [PageBookmark]
    }
}
