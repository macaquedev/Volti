import Foundation
import GRDB
import Observation

@MainActor
@Observable
final class LibraryModel {
    private(set) var scores: [Score] = [] { didSet { rebuildDerived(previous: oldValue) } }
    @ObservationIgnored private var titleLocale = Locale.current
    @ObservationIgnored private var uniqueEntryIDs = true
    private(set) var ignoreArticles = SortKey.ignoreArticles
    private(set) var scoresByTitle: [Score] = []
    private(set) var scoreSorts = ScoreSort.available(in: [])
    private(set) var scoresByID: [Int64: Score] = [:]
    private(set) var ignoreSetlistArticles = SortKey.preference(SettingsKeys.ignoreSetlistArticles)
    private(set) var ignoreCategoryArticles = SortKey.preference(SettingsKeys.ignoreCategoryArticles)
    private(set) var setlists: [Setlist] = [] {
        didSet { cachedTitlesByScore = nil; sortSetlists() }
    }
    private(set) var setlistsByTitle: [Setlist] = []
    private(set) var setlistItems: [SetlistItem] = [] {
        didSet {
            cachedTitlesByScore = nil
            orderedItemsBySetlist.removeAll()
            itemsBySetlist = Dictionary(grouping: setlistItems, by: \.setlistID)
        }
    }
    @ObservationIgnored private var cachedTitlesByScore: [Int64: [String]]?
    private var itemsBySetlist: [Int64: [SetlistItem]] = [:]
    @ObservationIgnored private var orderedItemsBySetlist: [Int64: [SetlistItem]] = [:]
    private(set) var bookmarks: [PageBookmark] = [] {
        didSet { bookmarksByScore.removeAll() }
    }
    @ObservationIgnored private var bookmarksByScore: [Int64: [PageBookmark]] = [:]
    private(set) var adjustments: [Int64: PageAdjustments] = [:]
    private(set) var flags: [PageFlag] = []
    private(set) var trashedScores: [Score] = []
    private(set) var hasLoaded = false
    private(set) var membership = LibrarySnapshot()
    private(set) var allScores: [Score] = []
    private var entriesByBookmark: [Int64: Score] = [:]
    private var showBookmarkItems = true
    /// Removal previews need every available entry and every occurrence, including
    /// other libraries. Browsing continues to use the active projection.
    private(set) var allEntries: [Score] = []
    private(set) var allSetlistItems: [SetlistItem] = []
    /// Global search includes Page and Item entries even when Sorting hides bookmarks.
    private(set) var visibleEntries: [Score] = []
    private(set) var allSetlists: [Setlist] = []
    private(set) var sortLibrariesByTitle = UserDefaults.standard.bool(forKey: LibrarySnapshot.titleOrderKey)

    var activeLibrary: ScoreLibrary? {
        membership.libraries.first { $0.id == membership.activeID }
    }

    var orderedLibraries: [ScoreLibrary] {
        let rows = membership.libraries
        return sortLibrariesByTitle ? SortKey.ordered(rows, ignoreArticles: false, by: \.title) : rows
    }

    func score(id: Int64?) -> Score? { id.flatMap { scoresByID[$0] } }

    /// Only the physical score owns the PDF and its page coordinates.
    func document(for entry: Score) -> Score? {
        guard let parent = score(id: entry.documentID), !parent.isBookmark,
              parent.sha256 == entry.sha256, parent.addedAt == entry.documentAddedAt else { return nil }
        return parent
    }

    func entry(for bookmark: PageBookmark) -> Score? {
        guard let id = bookmark.id, let entry = entriesByBookmark[id],
              entry.parentScoreID == bookmark.scoreID, entry.bookmarkStart == bookmark.startPage,
              entry.bookmarkEnd == bookmark.endPage else { return nil }
        return entry
    }

    /// Counts, summaries and membership include every occurrence in snapshot order.
    func unsortedItems(in setlistID: Int64?) -> [SetlistItem] {
        guard let setlistID else { return [] }
        return itemsBySetlist[setlistID] ?? []
    }

    func items(in setlistID: Int64?) -> [SetlistItem] {
        // Read the observable source even on a cache hit.
        guard let setlistID, let rows = itemsBySetlist[setlistID] else { return [] }
        if let cached = orderedItemsBySetlist[setlistID] { return cached }
        let ordered = rows.sorted { $0.position < $1.position }
        orderedItemsBySetlist[setlistID] = ordered
        return ordered
    }

    /// Titles of the setlists each score appears in, for the setlist filters.
    func setlistTitlesByScore() -> [Int64: [String]] {
        // Observe both inputs even on a cache hit. A rename or membership
        // edit may change the filter while every score stays the same.
        let lists = setlists, rows = setlistItems
        if let cachedTitlesByScore { return cachedTitlesByScore }
        let titles = Dictionary(uniqueKeysWithValues: lists.compactMap { setlist in setlist.id.map { ($0, setlist.title) } })
        var result: [Int64: [String]] = [:]
        for item in rows {
            guard let scoreID = item.scoreID, let title = titles[item.setlistID] else { continue }
            if !(result[scoreID]?.contains(title) ?? false) { result[scoreID, default: []].append(title) }
        }
        cachedTitlesByScore = result
        return result
    }

    func scores(in setlistID: Int64?) -> [Score] {
        items(in: setlistID).compactMap { score(id: $0.scoreID) }
    }

    func bookmarks(for scoreID: Int64?) -> [PageBookmark] {
        guard let scoreID else { return [] }
        // Observe the source even on a cache hit, so a bookmark edit refreshes
        // the menu and any active seek preview without publishing cache writes.
        let snapshot = bookmarks
        if let cached = bookmarksByScore[scoreID] { return cached }
        let rows = snapshot.filter { $0.scoreID == scoreID }.sorted { $0.startPage < $1.startPage }
        bookmarksByScore[scoreID] = rows
        return rows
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
        // Preferences can change while every database row stays the same.
        let notifications = [UserDefaults.didChangeNotification, NSLocale.currentLocaleDidChangeNotification]
        let tokens = notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshSortPreference() }
            }
        }
        defer { for token in tokens { NotificationCenter.default.removeObserver(token) } }
        refreshSortPreference()
        async let crops: Void = observeCrops(dbQueue)
        let observation = ValueObservation.tracking { db in
            Snapshot(
                membership: try LibrarySnapshot.load(db),
                scores: try Score.availableEntries.fetchAll(db),
                trashed: try Score.filter(Column("deletedAt") != nil && Column("bookmarkID") == nil).order(Column("deletedAt").desc).fetchAll(db),
                flags: try PageFlag.fetchAll(db),
                setlists: try Setlist.order(Column("position")).fetchAll(db),
                items: try SetlistItem.fetchAll(db),
                bookmarks: try PageBookmark.fetchAll(db))
        }
        do {
            for try await snapshot in observation.values(in: dbQueue) {
                let changedLibrary = membership != snapshot.membership
                if changedLibrary { membership = snapshot.membership }
                let changedScores = updateAllEntries(snapshot)
                let visible = snapshot.visible
                if changedLibrary || changedScores {
                    updateIndexes(visible.scores)
                }
                if visible.setlists != setlists { setlists = visible.setlists }
                if visible.items != setlistItems { setlistItems = visible.items }
                if visible.bookmarks != bookmarks { bookmarks = visible.bookmarks }
                if visible.flags != flags { flags = visible.flags }
                // Recently Deleted is a recovery surface for the entire collection.
                if snapshot.trashed != trashedScores { trashedScores = snapshot.trashed }
                hasLoaded = true
            }
        } catch {}
        await crops
    }

    private func updateIndexes(_ entries: [Score]) {
        var byID: [Int64: Score] = [:], byBookmark: [Int64: Score] = [:]
        for entry in entries {
            if let id = entry.id, byID[id] == nil { byID[id] = entry }
            if let id = entry.bookmarkID { byBookmark[id] = entry }
        }
        // Child-only libraries also load the parent for reading. Validate
        // uniqueness against the rows actually indexed, including that parent.
        uniqueEntryIDs = byID.count == entries.count
        scoresByID = byID
        if entriesByBookmark != byBookmark { entriesByBookmark = byBookmark }
        if let active = membership.activeID {
            let assigned = membership.scores[active] ?? []
            visibleEntries = entries.filter { $0.belongs(to: assigned) }
        } else {
            visibleEntries = entries
        }
        scores = listed(visibleEntries)
    }

    private func updateAllEntries(_ snapshot: Snapshot) -> Bool {
        let changedScores = allEntries != snapshot.scores
        if changedScores {
            allEntries = snapshot.scores
            allScores = listed(allEntries)
        }
        if allSetlists != snapshot.setlists { allSetlists = snapshot.setlists }
        if allSetlistItems != snapshot.items { allSetlistItems = snapshot.items }
        return changedScores
    }

    // Hiding Items in Sorting only changes browsing. Existing setlist
    // occurrences and the Bookmarks menu must keep resolving both kinds.
    private func listed(_ entries: [Score]) -> [Score] {
        entries.filter { !$0.isBookmark || (showBookmarkItems && $0.isItemBookmark) }
    }

    /// Named counts include both bookmark kinds and placeholders. All Libraries
    /// reflects the current Scores menu, including the Sorting preference.
    func itemCount(in library: ScoreLibrary?) -> Int {
        guard let library else { return allScores.count }
        let assigned = membership.scores[library.id] ?? []
        return allEntries.lazy.filter { $0.belongs(to: assigned) }.count
            + membership.placeholderCounts[library.id, default: 0]
    }

    private func rebuildDerived(previous: [Score]) {
        let sorts = ScoreSort.available(in: scores)
        if scoreSorts != sorts { scoreSorts = sorts }
        // A page turn changes the rows, not their order. Equal sort keys retain
        // fetch order, so require the same ID sequence and unique non-nil IDs.
        if uniqueEntryIDs, titleLocale == Locale.current,
           previous.elementsEqual(scores, by: { $0.id == $1.id && $0.title == $1.title }) {
            scoresByTitle = scoresByTitle.compactMap { score in score.id.flatMap { scoresByID[$0] } }
        } else {
            sortTitles()
        }
    }

    private func sortTitles() {
        titleLocale = .current
        scoresByTitle = SortKey.ordered(scores, ignoreArticles: ignoreArticles)
    }

    private func sortSetlists() {
        setlistsByTitle = SortKey.ordered(setlists, ignoreArticles: ignoreSetlistArticles, by: \.title)
    }

    private func refreshSortPreference() {
        let show = UserDefaults.standard.object(forKey: SettingsKeys.showBookmarks) as? Bool ?? true
        if showBookmarkItems != show {
            showBookmarkItems = show
            scores = listed(visibleEntries)
            allScores = listed(allEntries)
        }
        let titleOrder = UserDefaults.standard.bool(forKey: LibrarySnapshot.titleOrderKey)
        if titleOrder != sortLibrariesByTitle { sortLibrariesByTitle = titleOrder }
        let localeChanged = titleLocale != Locale.current
        let items = SortKey.ignoreArticles
        if items != ignoreArticles || localeChanged {
            ignoreArticles = items
            sortTitles()
        }
        let lists = SortKey.preference(SettingsKeys.ignoreSetlistArticles)
        if lists != ignoreSetlistArticles || localeChanged {
            ignoreSetlistArticles = lists
            sortSetlists()
        }
        let categories = SortKey.preference(SettingsKeys.ignoreCategoryArticles)
        if categories != ignoreCategoryArticles { ignoreCategoryArticles = categories }
    }

    private struct Snapshot: Sendable {
        let membership: LibrarySnapshot
        let scores: [Score]
        let trashed: [Score]
        let flags: [PageFlag]
        let setlists: [Setlist]
        let items: [SetlistItem]
        let bookmarks: [PageBookmark]

        // Resolve all related tables from the same committed read. Retain each
        // list's original item IDs, including unavailable entries, so reordering
        // or editing a filtered view can never renumber or drop hidden scores.
        var visible: Self {
            guard let active = membership.activeID else { return self }
            let assigned = membership.scores[active] ?? []
            // A legacy child-only assignment needs its parent for reading and
            // flags. It does not grant membership to that parent or siblings.
            var parents = Set<Int64>()
            var directBookmarks = Set<Int64>()
            for entry in scores where entry.isBookmark && entry.id.map(assigned.contains) == true {
                if let owner = entry.parentScoreID { parents.insert(owner) }
                if let id = entry.bookmarkID { directBookmarks.insert(id) }
            }
            let scoreIDs = assigned.union(parents)
            let listIDs = membership.setlists[active] ?? []
            return Self(membership: membership,
                        scores: scores.filter { $0.belongs(to: assigned) || $0.id.map(parents.contains) == true },
                        trashed: trashed,
                        flags: flags.filter { scoreIDs.contains($0.scoreID) },
                        setlists: setlists.filter { $0.id.map(listIDs.contains) ?? false },
                        items: items.filter { listIDs.contains($0.setlistID) },
                        bookmarks: bookmarks.filter {
                            assigned.contains($0.scoreID) || $0.id.map(directBookmarks.contains) == true
                        })
        }
    }
}

private extension Score {
    func belongs(to assigned: Set<Int64>) -> Bool {
        guard let id else { return false }
        return assigned.contains(id) || (isBookmark && documentID.map(assigned.contains) == true)
    }
}
