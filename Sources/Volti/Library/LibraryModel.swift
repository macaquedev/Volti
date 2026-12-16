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
    private(set) var adjustments: [Int64: PageAdjustments] = [:]
    private(set) var flags: [PageFlag] = []
    private(set) var trashedScores: [Score] = []
    private(set) var hasLoaded = false

    func score(id: Int64?) -> Score? { id.flatMap { scoresByID[$0] } }

    func items(in setlistID: Int64?) -> [SetlistItem] {
        setlistItems.filter { $0.setlistID == setlistID }.sorted { $0.position < $1.position }
    }

    /// Titles of the setlists each score appears in, for the setlist filters.
    func setlistTitlesByScore() -> [Int64: [String]] {
        let titles = Dictionary(uniqueKeysWithValues: setlists.compactMap { setlist in setlist.id.map { ($0, setlist.title) } })
        var result: [Int64: [String]] = [:]
        for item in setlistItems {
            guard let scoreID = item.scoreID, let title = titles[item.setlistID] else { continue }
            if !(result[scoreID]?.contains(title) ?? false) { result[scoreID, default: []].append(title) }
        }
        return result
    }

    func scores(in setlistID: Int64?) -> [Score] {
        items(in: setlistID).compactMap { score(id: $0.scoreID) }
    }

    func bookmarks(for scoreID: Int64?) -> [PageBookmark] {
        bookmarks.filter { $0.scoreID == scoreID }.sorted { $0.startPage < $1.startPage }
    }

    func flags(for scoreID: Int64?) -> [PageFlag] {
        flags.filter { $0.scoreID == scoreID }.sorted { $0.page < $1.page }
    }

    // Crop rows change far less often than the current page or other score fields.
    // Observe them independently so turning a page never reloads every saved crop.
    private func observeCrops(_ dbQueue: DatabaseQueue) async {
        let observation = ValueObservation.tracking { db in
            Dictionary(grouping: try PageCrop.fetchAll(db), by: \.scoreID)
                .mapValues(PageAdjustments.init(rows:))
        }
        do {
            for try await snapshot in observation.values(in: dbQueue) {
                if snapshot != adjustments { adjustments = snapshot }
            }
        } catch {}
    }

    func observe(_ dbQueue: DatabaseQueue) async {
        async let crops: Void = observeCrops(dbQueue)
        let observation = ValueObservation.tracking { db in
            Snapshot(
                scores: try Score.filter(Column("deletedAt") == nil).fetchAll(db),
                trashed: try Score.filter(Column("deletedAt") != nil).order(Column("deletedAt").desc).fetchAll(db),
                flags: try PageFlag.fetchAll(db),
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
                if snapshot.flags != flags { flags = snapshot.flags }
                if snapshot.trashed != trashedScores { trashedScores = snapshot.trashed }
                hasLoaded = true
            }
        } catch {}
        await crops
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
        let trashed: [Score]
        let flags: [PageFlag]
        let setlists: [Setlist]
        let items: [SetlistItem]
        let bookmarks: [PageBookmark]
    }
}
