// Synthetic rows allow missing and duplicate IDs that a primary key normally excludes.
struct Score: Equatable, Identifiable {
    var id: Int64?
    var title: String
    var sha256 = "original"
    var addedAt = Date.distantPast
    var documentAddedAt = Date.distantPast
    var lastPage = 0
    var composer = ""
    var lastOpenedAt: Date?
    var tempo: Int?
    var durationSeconds: Int?
    var reference: String?
    var rating = 0
    var difficulty = 0
    var musicalKey: String?
    var bookmarkID: Int64?
    var parentScoreID: Int64?
    var isItemBookmark = false
    var pageCount = 1
    var bookmarkStart: Int?
    var bookmarkEnd: Int?
    var isBookmark: Bool { bookmarkID != nil }
}

struct PageFlag { let scoreID: Int64 }

struct Setlist: Equatable {
    let id: Int64?
    let title: String
    var parentID: Int64?
    var isFolder = false
}

struct SetlistItem: Equatable {
    var setlistID: Int64
    let scoreID: Int64?
    var placeholder: String?
    var placeholderTitle: String? { placeholder }
    private let storedPosition: Int
    @MainActor static var positionReads = 0
    @MainActor var position: Int {
        Self.positionReads += 1
        return storedPosition
    }

    init(setlistID: Int64, scoreID: Int64?, placeholder: String? = nil, position: Int = 0) {
        self.setlistID = setlistID
        self.scoreID = scoreID
        self.placeholder = placeholder
        storedPosition = position
    }
}

@MainActor
enum SortKey {
    static var ignoreArticles = true
    static var settings: [String: Bool] = [:]
    static var setlistSorts = 0
    nonisolated static func sectionLetter(_ title: String, ignoreArticles: Bool) -> String {
        ReferenceSortKey.sectionLetter(title, ignoreArticles: ignoreArticles)
    }
    static func preference(_ key: String) -> Bool { settings[key] ?? true }
    static func ordered<T>(_ items: [T], ignoreArticles: Bool, by name: (T) -> String) -> [T] {
        if T.self == Setlist.self { setlistSorts += 1 }
        return ReferenceSortKey.ordered(items, ignoreArticles: ignoreArticles, by: name)
    }
    static var calls = 0
    static func ordered(_ scores: [Score], ignoreArticles: Bool) -> [Score] {
        calls += 1
        return ReferenceSortKey.ordered(scores, ignoreArticles: ignoreArticles)
    }
}

private func checkPickerAdditions() {
    let a = Score(id: 1, title: "A"), b = Score(id: 2, title: "B")
    let repeated = SetlistItem(setlistID: 10, scoreID: 1)
    let cue = SetlistItem(setlistID: 10, scoreID: nil, placeholder: "Cue")
    let original = [repeated, repeated, cue].map(DraftItem.init)
    var draft = original
    var selected: UUID? = draft[1].id
    func add(_ scores: [Score]) {
        DraftItem.add(scores, in: 10, to: &draft, replacing: &selected)
    }

    add([b, a])
    precondition(draft.map(\.scoreID) == [1, 2, 1, nil] && selected == nil)
    precondition(draft[0] == original[0] && draft[3] == original[2])
    add([b, b])
    precondition(draft.map(\.scoreID) == [1, 2, 1, nil, 2, 2] && Set(draft.map(\.id)).count == 6)
    selected = draft[3].id
    add([a])
    precondition(draft.map(\.scoreID) == [1, 2, 1, 1, 2, 2] && selected == nil)
    selected = draft[1].id
    add([])
    precondition(draft.map(\.scoreID) == [1, 1, 1, 2, 2] && selected == nil)
    let before = draft
    add([])
    selected = original[1].id
    add([b])
    precondition(draft == before && selected == original[1].id)
    selected = draft[0].id
    add([a, Score(id: nil, title: "Missing")])
    precondition(draft == before && selected == draft[0].id)
    precondition(original.map(\.record) == [repeated, repeated, cue])
}

extension LibraryModel {
    func checkLibraries() {
        let first = ScoreLibrary(id: 1, title: "Zone", position: 0)
        let second = ScoreLibrary(id: 2, title: "Alto", position: 1)
        membership = LibrarySnapshot()
        membership.libraries = [first, second]
        membership.scores = [first.id: [1], second.id: [1, 2]]
        membership.setlists = [first.id: [10], second.id: [11]]
        sortLibrariesByTitle = true
        precondition(orderedLibraries == [second, first])
        sortLibrariesByTitle = false
        precondition(orderedLibraries == [first, second] && activeLibrary == nil)
        let rows = [Setlist(id: 10, title: "Hidden folder", parentID: 11), Setlist(id: 11, title: "Folder")]
        let items = [SetlistItem(setlistID: 10, scoreID: 1), SetlistItem(setlistID: 10, scoreID: nil),
                     SetlistItem(setlistID: 10, scoreID: 2), SetlistItem(setlistID: 11, scoreID: 1)]
        func read() -> Snapshot {
            Snapshot(membership: membership, scores: [Score(id: 1, title: "Common"), Score(id: 2, title: "Alto")],
                     trashed: [], flags: [PageFlag(scoreID: 1), PageFlag(scoreID: 2)],
                     setlists: rows, items: items,
                     bookmarks: [PageBookmark(scoreID: 2, title: "B", startPage: 1, createdAt: .distantPast)]).visible
        }
        precondition(read().scores.count == 2 && read().setlists.count == 2)
        membership.activeID = 1
        let all = Snapshot(membership: membership, scores: [Score(id: 1, title: "Common"), Score(id: 2, title: "Alto")],
                           trashed: [], flags: [], setlists: rows, items: items, bookmarks: [])
        precondition(updateAllEntries(all))
        precondition(allEntries.map(\.id) == [1, 2] && allSetlistItems == items)
        let changed = Snapshot(membership: membership, scores: all.scores, trashed: [], flags: [], setlists: rows,
                               items: Array(items.dropLast()), bookmarks: [])
        precondition(!updateAllEntries(changed) && allSetlistItems == Array(items.dropLast()))
        precondition(!updateAllEntries(all))
        let zone = read()
        precondition(activeLibrary == first && zone.scores.map(\.id) == [1])
        precondition(zone.flags.map(\.scoreID) == [1] && zone.bookmarks.isEmpty)
        precondition(zone.items.map(\.scoreID) == [1, nil, 2])
        precondition(allSetlistItems == items && allEntries.map(\.id) == [1, 2])
        setlistItems = zone.items
        precondition(unsortedItems(in: 10) == zone.items && unsortedItems(in: 11).isEmpty)
        setlists = zone.setlists
        precondition(setlists(in: nil, sort: .manual).map(\.id) == [10])
        precondition(setlists.first?.parentID == 11)
        membership.activeID = 2
        let alto = read()
        setlistItems = alto.items
        precondition(setlistTitlesByScore().isEmpty)
        precondition(unsortedItems(in: 10).isEmpty && unsortedItems(in: 11) == alto.items)
        precondition(alto.items.map(\.setlistID) == [11] && alto.bookmarks.first?.scoreID == 2)
        membership.activeID = 3
        precondition(read().scores.isEmpty && read().items.isEmpty)
        print("Passed library order and scope, retained occurrences and hidden parent navigation")
    }

    func checkButtonItems() {
        let parent = Score(id: 1, title: "Suite", pageCount: 8)
        let page = Score(id: 2, title: "Page", bookmarkID: 10, parentScoreID: 1, bookmarkStart: 4)
        var item = Score(id: 3, title: "Solo", bookmarkID: 11, parentScoreID: 1, isItemBookmark: true,
                         pageCount: 2, bookmarkStart: 3, bookmarkEnd: 4)
        bookmarks = [PageBookmark(id: 11, scoreID: 1, title: "Solo", startPage: 3, endPage: 4, createdAt: .distantPast)]
        updateIndexes([parent, page, item])
        let nested = ButtonDestination(scoreID: 1, bookmarkID: 11, offset: 1)
        let direct = ButtonDestination(scoreID: 3, offset: 1)
        precondition(buttonItem(.init(scoreID: 1, offset: 2))?.page == 2)
        precondition(buttonItem(.init(scoreID: 2))?.page == 4)
        precondition(buttonItem(.init(scoreID: 2, offset: 1)) == nil)
        precondition(buttonItem(direct)?.score == item && buttonItem(direct)?.page == 1)
        precondition(buttonItem(nested)?.score == item && buttonItem(nested)?.page == 1)
        precondition(buttonItem(nested)?.bookmark == bookmarks.first)
        precondition(buttonItem(.init(scoreID: 1, bookmarkID: 11, offset: 2)) == nil)
        bookmarks[0].startPage = 5
        bookmarks[0].endPage = 6
        precondition(buttonItem(nested) == nil)
        item.bookmarkStart = 5
        item.bookmarkEnd = 6
        updateIndexes([parent, item])
        precondition(buttonItem(nested)?.score == item && buttonItem(nested)?.page == 1)
        updateIndexes([parent])
        precondition(buttonItem(nested) == nil && buttonItem(direct) == nil)
        print("Passed Page and Item button destinations, moved and unavailable bookmarks")
    }

    func checkBookmarkEntries() {
        let parent = Score(id: 1, title: "Suite")
        let page = Score(id: 2, title: "Page", bookmarkID: 10, parentScoreID: 1)
        let item = Score(id: 3, title: "Solo", bookmarkID: 11, parentScoreID: 1, isItemBookmark: true, pageCount: 3)
        let entries = [parent, page, item]
        updateIndexes(entries)
        precondition(scores == [parent, item] && scoresByTitle == [item, parent])
        precondition(entriesByBookmark[10] == page && entriesByBookmark[11] == item)
        showBookmarkItems = false
        updateIndexes(entries)
        precondition(scoresByTitle == [parent] && score(id: 3) == item && score(id: 2) == page)
        showBookmarkItems = true
        let named = ScoreLibrary(id: 7, title: "Subset", position: 0)
        allEntries = entries
        allScores = listed(entries)
        func select(_ ids: Set<Int64>) {
            membership.scores = [named.id: ids]
            membership.activeID = named.id
            let visible = Snapshot(membership: membership, scores: entries, trashed: [], flags: [],
                                   setlists: [], items: [], bookmarks: []).visible
            updateIndexes(visible.scores)
        }
        select([1])
        precondition(visibleEntries == entries && scores == [parent, item])
        precondition(itemCount(in: nil) == 2 && itemCount(in: named) == 3)
        showBookmarkItems = false
        allScores = listed(entries)
        select([1, 3])
        precondition(visibleEntries == entries && scores == [parent] && scoresByTitle == [parent])
        precondition(itemCount(in: nil) == 1 && itemCount(in: named) == 3)
        membership.placeholderCounts[named.id] = 1
        precondition(itemCount(in: named) == 4)
        membership.placeholderCounts.removeAll()
        select([999])
        precondition(scores.isEmpty && visibleEntries.isEmpty && scoresByID.isEmpty && itemCount(in: named) == 0)
        showBookmarkItems = true
        membership.scores = [7: [3]]
        membership.activeID = 7
        let marks = [PageBookmark(id: 10, scoreID: 1, title: "Page", startPage: 0, createdAt: .distantPast),
                     PageBookmark(id: 11, scoreID: 1, title: "Solo", startPage: 0, endPage: 0, createdAt: .distantPast)]
        let subset = Snapshot(membership: membership, scores: entries, trashed: [], flags: [PageFlag(scoreID: 1)],
                              setlists: [], items: [], bookmarks: marks).visible
        precondition(subset.bookmarks.map(\.id) == [11])
        updateIndexes(subset.scores)
        precondition(scores == [item] && score(id: 1) == parent && subset.flags.map(\.scoreID) == [1])
        precondition(visibleEntries == [item] && itemCount(in: named) == 1)
        var changed = item
        changed.lastPage = 2
        let sorts = SortKey.calls
        updateIndexes([parent, changed])
        precondition(scoresByTitle == [changed] && score(id: 1) == parent)
        precondition(SortKey.calls == sorts, "Page turn re-sorted a child-only library")
        updateIndexes([])
        precondition(scoresByID.isEmpty && entriesByBookmark.isEmpty)
        print("Passed Item visibility, Page lookup, shared flags and restricted parent browsing")
    }

    func checkBookmarks() {
        func row(_ score: Int64, _ title: String, _ start: Int, _ end: Int? = nil) -> PageBookmark {
            PageBookmark(scoreID: score, title: title, startPage: start, endPage: end, createdAt: .distantPast)
        }
        let opening = row(1, "Opening", 0, 4)
        let second = row(1, "Second", 2)
        let other = row(2, "Other", 0)
        let first = row(1, "First", 2, 3)
        let input = [second, other, opening, first]
        bookmarks = input
        precondition(bookmarks == input && bookmarks(for: 1) == [opening, second, first])
        precondition(bookmarks(for: nil).isEmpty && bookmarks(for: 3).isEmpty)
        precondition(bookmarks(for: 2) == [other])
        precondition(bookmarks(for: 1).label(at: 2) == "First, page 1")
        precondition(bookmarks(for: 1).label(at: 3) == "First, page 2")
        precondition(bookmarks(for: 1).label(at: 4) == "Opening, page 5")
        var notified = false
        withObservationTracking {
            _ = bookmarks(for: 1) // A cached read must still observe the source.
        } onChange: {
            MainActor.assumeIsolated { notified = true }
        }
        bookmarks = [opening, row(1, "Revised", 2, 2)]
        precondition(notified)
        precondition(bookmarks(for: 1).label(at: 2) == "Revised" && bookmarks(for: 2).isEmpty)
        bookmarks = []
        precondition(bookmarks(for: 1).isEmpty)
        print("Passed per-score bookmark lookup, stable seek labels, snapshot replacement and removal")
    }

    func checkSetlistItems() {
        checkPickerAdditions()
        updateIndexes([Score(id: 1, title: "A"), Score(id: 2, title: "B")])
        let first = SetlistItem(setlistID: 10, scoreID: 1, position: 2)
        let repeated = SetlistItem(setlistID: 10, scoreID: 1)
        let tied = SetlistItem(setlistID: 10, scoreID: 2)
        let missing = SetlistItem(setlistID: 10, scoreID: 99, position: 1)
        let cue = SetlistItem(setlistID: 10, scoreID: nil, placeholder: "Cue")
        let other = SetlistItem(setlistID: 11, scoreID: 2)
        let input = [first, other, repeated, missing, cue, tied]
        setlists = [Setlist(id: 10, title: "Night"), Setlist(id: 11, title: "Day")]
        setlistItems = input
        precondition(setlistTitlesByScore()[1] == ["Night"])
        var titleChanged = false
        withObservationTracking { _ = setlistTitlesByScore() } onChange: {
            MainActor.assumeIsolated { titleChanged = true }
        }
        setlists[0] = Setlist(id: 10, title: "Evening")
        precondition(titleChanged && setlistTitlesByScore()[1] == ["Evening"])
        precondition(unsortedItems(in: 10) == [first, repeated, missing, cue, tied])
        precondition(items(in: 10) == [repeated, cue, tied, missing, first])
        let reads = SetlistItem.positionReads
        precondition(scores(in: 10).map(\.id) == [1, 2, 1])
        precondition(SetlistItem.positionReads == reads, "Repeated lookup sorted the same setlist twice")
        precondition(items(in: 11) == [other] && items(in: nil).isEmpty && items(in: 12).isEmpty)
        precondition(setlistItems == input)
        var notified = false
        withObservationTracking {
            _ = items(in: 10)
        } onChange: {
            MainActor.assumeIsolated { notified = true }
        }
        var membershipChanged = false
        withObservationTracking { _ = setlistTitlesByScore() } onChange: {
            MainActor.assumeIsolated { membershipChanged = true }
        }
        var moved = cue
        moved.setlistID = 11
        setlistItems = [moved, tied, repeated, other]
        precondition(membershipChanged && setlistTitlesByScore()[99] == nil)
        precondition(notified && items(in: 10) == [tied, repeated] && items(in: 11) == [moved, other])
        setlistItems = []
        precondition(setlistTitlesByScore().isEmpty)
        precondition(unsortedItems(in: 10).isEmpty && items(in: 11).isEmpty)
        print("Passed setlist grouping, stable positions, repeated and unavailable entries, moves and observation")
    }

    func checkFlatSetlists() {
        setlists = [Setlist(id: 1, title: "Night", isFolder: true),
                    Setlist(id: 2, title: "Night", parentID: 1),
                    Setlist(id: 3, title: "Dawn"),
                    Setlist(id: 4, title: "Night")]
        allSetlists = setlists + [Setlist(id: 5, title: "Night")]
        updateIndexes([Score(id: 10, title: "Song", lastOpenedAt: .now)])
        setlistItems = [SetlistItem(setlistID: 2, scoreID: 10)]
        precondition(flatSetlists(for: .manual, matching: "").map(\.id) == [2, 3, 4])
        precondition(flatSetlists(for: .fresh, matching: "").map(\.id) == [2, 3, 4])
        precondition(flatSetlists(for: .alphabetical, matching: "").map(\.id) == [3, 2, 4])
        precondition(flatSetlists(for: .manual, matching: "IGH").map(\.id) == [2, 4])
        precondition(flatSetlists(for: .manual, matching: "night", excluding: 2).map(\.id) == [4])
        precondition(flatSetlists(for: .manual, matching: " night ").isEmpty)
    }

    func checkSortChoices() {
        var rich = Score(id: 1, title: "One", reference: "Vol 1", musicalKey: "D minor")
        let plain = Score(id: 2, title: "Two")
        let basic: Set<ScoreSort> = [.title, .newest, .tempo]
        let expanded = basic.union([.reference, .key])
        membership.scores = [1: [1], 2: [2]]
        func select(_ id: Int64?) {
            membership.activeID = id
            let snapshot = Snapshot(membership: membership, scores: [rich, plain], trashed: [], flags: [],
                                    setlists: [], items: [], bookmarks: [])
            updateIndexes(snapshot.visible.scores)
        }
        select(nil)
        precondition(scoreSorts == expanded)
        select(2)
        precondition(scoreSorts == basic)
        precondition(SetlistItemSort.metadata(.key).choices(in: scoreSorts).contains(.metadata(.key)))
        select(1)
        precondition(scoreSorts == expanded)
        rich.reference = " "
        rich.musicalKey = "invalid"
        select(1)
        precondition(scoreSorts == basic)
        rich.musicalKey = "C"
        select(1)
        precondition(scoreSorts == basic.union([.key]))
    }

    func checkSetlistMetadataOrder() {
        precondition(SetlistItemSort.allCases.map(\.title) == [
            "Manual", "Title", "Fresh", "Shuffle", "Reference", "Rating", "Difficulty", "Key", "Tempo", "Duration"
        ])
        precondition(SetlistItemSort.manual.choices(in: ScoreSort.available(in: []))
            == [.manual, .title, .fresh, .shuffle, .metadata(.tempo)])
        let played = Date(timeIntervalSinceReferenceDate: 30)
        updateIndexes([
            Score(id: 1, title: "J", lastOpenedAt: .distantFuture, tempo: 80, durationSeconds: 20, reference: "Volume 2",
                  rating: 2, difficulty: 3, musicalKey: "Dm"),
            Score(id: 2, title: "Mark", lastOpenedAt: played, rating: 4),
            Score(id: 3, title: "Music", lastOpenedAt: played, tempo: 80, durationSeconds: 20, reference: "Volume 10",
                  rating: 4, difficulty: 1, musicalKey: "C"),
            Score(id: 4, title: "Edited", tempo: 120, durationSeconds: 10, reference: "Volume 2",
                  rating: 4, difficulty: 1, musicalKey: "D minor")
        ])
        let input: [Int64?] = [1, nil, 1, 2, 3, 4, 1]
        let rows = input.enumerated().map { index, id in
            DraftItem(SetlistItem(setlistID: 1, scoreID: id, placeholder: id == nil ? "Cue" : nil, position: index))
        }
        func check(_ sort: SetlistItemSort, _ positions: [Int], _ headings: [String] = []) {
            let result = sort.arrange(rows, library: self, seed: 0, scoreID: \.scoreID,
                                      placeholder: \.placeholderTitle, identity: { $0.id.hashValue })
            precondition(result.rows == positions.map { rows[$0] })
            precondition(result.sections.map(\.letter) == headings)
            if !headings.isEmpty { precondition(result.sections.flatMap(\.rows) == result.rows) }
        }
        check(.manual, Array(input.indices))
        check(.fresh, [1, 5, 3, 4, 0, 2, 6])
        for seed: UInt64 in [0, 42, .max] {
            func shuffled() -> [DraftItem] {
                SetlistItemSort.shuffle.arrange(rows, library: self, seed: seed, scoreID: \.scoreID,
                                                placeholder: \.placeholderTitle, identity: { $0.id.hashValue }).rows
            }
            let first = shuffled()
            precondition(first == shuffled() && first.count == rows.count && Set(first.map(\.id)) == Set(rows.map(\.id)))
        }
        check(.title, [1, 5, 0, 2, 6, 3, 4], ["C", "E", "J", "M"])
        check(.metadata(.reference), [5, 0, 2, 6, 4, 3, 1], ["V", "×"])
        check(.metadata(.rating), [5, 3, 4, 0, 2, 6, 1], ["★★★★", "★★", "×"])
        check(.metadata(.difficulty), [0, 2, 6, 5, 4, 3, 1], ["●●●", "●", "×"])
        check(.metadata(.key), [4, 5, 0, 2, 6, 3, 1], ["C", "D m", "×"])
        check(.metadata(.tempo), [0, 2, 4, 6, 5, 1, 3])
        check(.metadata(.duration), [5, 0, 2, 4, 6, 1, 3])
    }

    func checkOccurrenceProjections() {
        let older = Score(id: 1, title: "A", lastOpenedAt: Date(timeIntervalSince1970: 1))
        let newer = Score(id: 2, title: "B", lastOpenedAt: Date(timeIntervalSince1970: 2))
        updateIndexes([newer, older])
        let pattern: [Int64?] = [2, 1, nil, 1, 99, 2, 1]
        let draft = (0..<4096).map { index in
            let id = pattern[index % pattern.count]
            return DraftItem(SetlistItem(setlistID: 10, scoreID: id, placeholder: id == nil ? "Cue" : nil, position: index))
        }
        for mode in [SetlistItemSort.fresh, .shuffle] {
            var reads = 0, hashes = 0
            let result = mode.arrange(draft, library: self, seed: 42, scoreID: {
                reads += 1
                return $0.scoreID
            }, placeholder: \.placeholderTitle, identity: {
                hashes += 1
                return $0.record.position
            })
            precondition(reads == (mode == .fresh ? draft.count : 0))
            precondition(hashes == (mode == .shuffle ? draft.count : 0))
            if mode == .fresh {
                let missing = draft.filter { $0.scoreID == nil || $0.scoreID == 99 }
                let played = draft.filter { $0.scoreID == 1 } + draft.filter { $0.scoreID == 2 }
                precondition(result.rows == missing + played)
            } else {
                precondition(Set(result.rows.map(\.id)) == Set(draft.map(\.id)))
            }
        }
    }

    func checkFreshSiblings() {
        let a = Score(id: 1, title: "A", lastOpenedAt: Date(timeIntervalSince1970: 1))
        let b = Score(id: 2, title: "B", lastOpenedAt: Date(timeIntervalSince1970: 2))
        updateIndexes([a, b])
        setlists = [Setlist(id: 1, title: "Folder", isFolder: true),
                    Setlist(id: 2, title: "Suite B", parentID: 1),
                    Setlist(id: 3, title: "Suite A", parentID: 1),
                    Setlist(id: 4, title: "Unplayed", parentID: 1),
                    Setlist(id: 5, title: "Suite C", parentID: 1),
                    Setlist(id: 6, title: "Suite outside", parentID: 99)]
        setlistItems = [SetlistItem(setlistID: 2, scoreID: 2), SetlistItem(setlistID: 2, scoreID: 1),
                        SetlistItem(setlistID: 3, scoreID: 1), SetlistItem(setlistID: 3, scoreID: 1),
                        SetlistItem(setlistID: 4, scoreID: nil, placeholder: "Pause"), SetlistItem(setlistID: 4, scoreID: 99),
                        SetlistItem(setlistID: 5, scoreID: 2), SetlistItem(setlistID: 6, scoreID: 2)]
        precondition(setlists(in: nil, sort: .fresh).map(\.id) == [1, 6])
        precondition(setlists(in: 1, sort: .fresh).map(\.id) == [4, 3, 2, 5])
        var later = a
        later.lastOpenedAt = .distantFuture
        updateIndexes([later, b])
        precondition(setlists(in: 1, sort: .fresh, matching: "suite").map(\.id) == [5, 2, 3])
    }

    func checkIndependentOrders() {
        updateIndexes([Score(id: 1, title: "The Aria", lastOpenedAt: .now), Score(id: 2, title: "Bass")])
        setlists = [Setlist(id: 1, title: "The Aria"), Setlist(id: 2, title: "Bass"), Setlist(id: 3, title: "A Trio", parentID: 1)]
        setlistItems = [SetlistItem(setlistID: 1, scoreID: 2), SetlistItem(setlistID: 1, scoreID: nil, placeholder: "A Cue"),
                        SetlistItem(setlistID: 1, scoreID: 1), SetlistItem(setlistID: 1, scoreID: 2)]
        func titles() -> [Int64?] {
            SetlistItemSort.title.arrange(setlistItems.map(DraftItem.init), library: self, seed: 0, scoreID: \.scoreID,
                                          placeholder: \.placeholderTitle, identity: { _ in 0 }).rows.map(\.scoreID)
        }
        let calls = SortKey.calls, lists = SortKey.setlistSorts
        precondition(titles() == [1, 2, 2, nil])
        precondition(setlists(in: nil, sort: .alphabetical).map(\.id) == [1, 2])
        precondition(setlists(in: nil, sort: .fresh).map(\.id) == [2, 1])
        SortKey.settings[SettingsKeys.ignoreCategoryArticles] = false
        refreshSortPreference()
        precondition(!ignoreCategoryArticles && SortKey.calls == calls && SortKey.setlistSorts == lists)
        SortKey.settings[SettingsKeys.ignoreSetlistArticles] = false
        refreshSortPreference()
        precondition(setlists(in: nil, sort: .alphabetical).map(\.id) == [2, 1])
        precondition(setlists(in: nil, sort: .manual).map(\.id) == [1, 2])
        precondition(setlists(in: 1, sort: .alphabetical, matching: "a trio").map(\.id) == [3])
        precondition(titles() == [1, 2, 2, nil] && SortKey.calls == calls && SortKey.setlistSorts == lists + 1)
        SortKey.ignoreArticles = false
        SortKey.settings = [:]
        refreshSortPreference()
        precondition(titles() == [nil, 2, 2, 1] && scoresByTitle.map(\.id) == [2, 1])
        precondition(ignoreCategoryArticles && setlists(in: nil, sort: .alphabetical).map(\.id) == [1, 2])
        precondition(SortKey.calls == calls + 1 && SortKey.setlistSorts == lists + 2)
        SortKey.ignoreArticles = true
    }

    func checkOrder() {
        var input = ["The Étude 10", "Study", "Étude 2", "Study"].enumerated()
            .map { Score(id: Int64($0.offset), title: $0.element) }

        func update(sorts: Bool, line: UInt = #line) {
            let before = SortKey.calls
            updateIndexes(input)
            precondition(SortKey.calls == before + (sorts ? 1 : 0), "Unexpected sort at line \(line)")
            let expected = ReferenceSortKey.ordered(input, ignoreArticles: SortKey.ignoreArticles)
            precondition(scoresByTitle == expected)
            for id in input.compactMap(\.id) {
                precondition(scoresByID[id] == input.first { $0.id == id })
            }
        }

        update(sorts: true)
        input[0].lastPage = 7
        input[1].composer = "Test"
        update(sorts: false)
        input.swapAt(1, 3) // Stable ties follow the incoming order.
        update(sorts: true)
        input[2].title = "A Song"
        update(sorts: true)
        SortKey.ignoreArticles = false
        refreshSortPreference()
        input[1].lastPage = 2
        update(sorts: false)
        titleLocale = Locale(identifier: "xx_TEST")
        update(sorts: true)
        input.append(Score(id: 9, title: "Another"))
        update(sorts: true)
        input.removeFirst()
        update(sorts: true)
        input[0].id = input[1].id
        update(sorts: true)
        input[1].lastPage = 8
        update(sorts: true)
        input[0].id = nil
        update(sorts: true)
        input[0].lastPage = 12
        update(sorts: true)
        input.removeAll()
        update(sorts: true)
        precondition(scoresByID.isEmpty)
    }
}
LibraryModel().checkLibraries()
LibraryModel().checkBookmarks()
LibraryModel().checkBookmarkEntries()
LibraryModel().checkButtonItems()
LibraryModel().checkSetlistItems()
LibraryModel().checkFlatSetlists()
LibraryModel().checkSortChoices()
LibraryModel().checkSetlistMetadataOrder()
LibraryModel().checkIndependentOrders()
LibraryModel().checkFreshSiblings()
LibraryModel().checkOccurrenceProjections()
LibraryModel().checkOrder()
print("Passed live score payloads, stable ties, preference and locale invalidation, structural and ambiguous IDs")

// The host extracts SearchPanel.open and TabsModel.currentEntry. Capture their
// effects without opening a reader or writing the user's recent bookmarks.
@MainActor
final class SearchOpener {
    let library: LibraryModel
    init(_ library: LibraryModel) { self.library = library }
    var tabs: SearchOpener { self }
    var app: SearchOpener { self }
    enum FlipScope { static func browsingQueue(_ scores: [Score]) -> [Score] { scores } }
    @MainActor enum RecentBookmarks {
        static var recorded: [PageBookmark] = []
        static func record(_ bookmark: PageBookmark) { recorded.append(bookmark) }
    }
    var pages: [Int] = []
    var tapped: Score?
    func open(_ score: Score, queue: [Score], startPage: Int) {
        precondition(queue.count == 1 && queue.first == tapped && score == library.score(id: tapped?.id))
        pages.append(startPage)
    }
    func tap(_ score: Score) {
        tapped = score
        open(score, in: [score])
    }

    final class Reader {
        var score: Score
        var documentHash: String
        var renderer: Bool? = true
        var page = 0
        init(_ score: Score) { self.score = score; documentHash = score.sha256 }
        func show(physicalPage: Int) { page = physicalPage }
    }
    enum Motion { static let chrome = true }
    struct ShortcutAction {
        static let notes = ShortcutAction()
        let isAvailable = false
    }
    var active: Reader?
    var shell: SearchOpener { self }
    var controlsVisible = true
    var dismissed = false
    var filter = true
    var reminders: [Int] = []
    func includes(_ score: Score, matching allowed: Bool) -> Bool { allowed }
    func withAnimation(_ animation: Bool, _ action: () -> Void) { action() }
    func dismissForReading() { dismissed = true }
    func open(_ score: Score, startPage: Int) { pages.append(startPage) }
    func showSearchNoteIfNeeded(for score: Score, page: Int) { reminders.append(page) }
    func tapText(_ score: Score, note: Bool) {
        openTextHit(score, page: 1, noteRevision: note ? score.sha256 : nil)
    }
    func renderText(_ id: Int64, revision: String? = nil) -> Score? {
        let entries = library.visibleEntries.filter { includes($0, matching: filter) }
        guard let position = textIndex(entries)[id] else { return nil }
        return textTarget(entries[position], page: 1, noteRevision: revision)
    }
}

extension LibraryModel {
    func checkSearchPages() {
        let result = Score(id: 4, title: "Cue", bookmarkID: 12, parentScoreID: 1, bookmarkStart: 3)
        var live = result
        let search = SearchOpener(self)
        func publish() {
            updateIndexes([live])
            bookmarks = [PageBookmark(id: 12, scoreID: 1, title: "Cue",
                startPage: live.bookmarkStart!, endPage: live.bookmarkEnd, createdAt: .distantPast)]
        }
        publish()
        search.tap(result)
        live.bookmarkStart = 1
        publish()
        search.tap(result)
        search.tap(live)
        live = result
        live.bookmarkEnd = 3
        live.isItemBookmark = true
        publish()
        search.tap(result)
        search.tap(live)
        live = result
        live.documentAddedAt = .distantFuture
        publish()
        search.tap(result)
        updateIndexes([])
        search.tap(result)
        let parent = Score(id: 1, title: "Suite", pageCount: 4)
        updateIndexes([parent])
        search.tap(parent)
        precondition(search.pages == [3, 1, 0, 0])
        precondition(SearchOpener.RecentBookmarks.recorded.map(\.startPage) == [3, 1, 3])
        print("Passed Search Page destinations, moves, Item conversion, replacement and removal")
    }
}
LibraryModel().checkSearchPages()

extension LibraryModel {
    func checkSearchText() {
        let parent = Score(id: 1, title: "Suite", pageCount: 4)
        for active in [false, true] {
            for note in [false, true] {
                let search = SearchOpener(self)
                let reader = SearchOpener.Reader(parent)
                if active { search.active = reader }
                func reject(_ entries: [Score]) {
                    updateIndexes(entries)
                    search.tapText(parent, note: note)
                    precondition(search.pages.isEmpty && reader.page == 0 && search.reminders.isEmpty)
                    precondition(!search.dismissed && search.controlsVisible)
                }
                // Child-only access loads the parent for reading without listing it.
                membership.activeID = 7
                membership.scores = [7: [3]]
                reject([parent, Score(id: 3, title: "Item", bookmarkID: 11, parentScoreID: 1, isItemBookmark: true)])
                precondition(score(id: 1) == parent)
                precondition(search.renderText(1) == nil)
                membership.activeID = nil
                var changed = parent
                changed.sha256 = "replacement"
                reject([changed])
                precondition(search.renderText(1) == changed)
                precondition(search.renderText(1, revision: parent.sha256) == nil)
                precondition(search.renderText(1, revision: changed.sha256) == changed)
                changed = parent
                changed.addedAt = .distantFuture
                reject([changed])
                changed = parent
                changed.pageCount = 1
                reject([changed])
                precondition(search.renderText(1) == nil)
                search.filter = false
                reject([parent])
                precondition(search.renderText(1) == nil)
                search.filter = true
                precondition(search.renderText(1) == parent)
                if active {
                    reader.renderer = nil
                    reject([parent])
                    reader.renderer = true
                    reader.documentHash = "old"
                    reject([parent])
                    reader.documentHash = parent.sha256
                }
                search.tapText(parent, note: note)
                precondition(search.pages == (active ? [] : [1]) && reader.page == (active ? 1 : 0))
                precondition(search.dismissed == active && search.controlsVisible != active)
                precondition(search.reminders == (note ? [1] : []))
            }
        }
        print("Passed annotation and note search targets, stale hits and disabled Notes behavior")
    }
}
LibraryModel().checkSearchText()

extension LibraryModel {
    func checkRetainedSearchResults() {
        let parent = Score(id: 1, title: "Suite", pageCount: 4)
        let item = Score(id: 3, title: "Solo", bookmarkID: 11, parentScoreID: 1, isItemBookmark: true,
                         pageCount: 2, bookmarkStart: 1, bookmarkEnd: 2)
        let cue = SetlistItem(setlistID: 10, scoreID: nil, placeholder: "Pause")
        setlistItems = [cue]
        let search = SearchOpener(self)
        let recorded = SearchOpener.RecentBookmarks.recorded
        updateIndexes([parent, item])
        bookmarks = [PageBookmark(id: 11, scoreID: 1, title: "Solo", startPage: 1, endPage: 2, createdAt: .distantPast)]

        // Retain a row from All Libraries. The parent still resolves for the Item.
        membership.activeID = 7
        membership.scores = [7: [3]]
        updateIndexes([parent, item])
        precondition(score(id: 1) == parent && visibleEntries == [item])
        search.tap(parent)
        precondition(search.pages.isEmpty, "Search opened a parent outside the active library")
        search.filter = false
        search.tap(item)
        precondition(search.pages.isEmpty && SearchOpener.RecentBookmarks.recorded == recorded)
        search.filter = true
        search.tap(item)
        precondition(search.pages == [0] && SearchOpener.RecentBookmarks.recorded == recorded + bookmarks)

        membership.activeID = nil
        var changed = parent
        changed.sha256 = "replaced"
        updateIndexes([changed])
        search.tap(parent)
        changed = parent
        changed.addedAt = .distantFuture
        updateIndexes([changed])
        search.tap(parent)
        updateIndexes([])
        search.tap(parent)
        updateIndexes([parent])
        search.filter = false
        search.tap(parent)
        precondition(search.pages == [0] && setlistItems == [cue])
        search.filter = true
        search.tap(parent)
        changed = parent
        changed.composer = "Revised"
        updateIndexes([changed])
        search.tap(parent)
        precondition(search.pages == [0, 0, 0])
        print("Passed retained Search results, Item-only scope, filters, replacements and fresh opens")
    }
}
LibraryModel().checkRetainedSearchResults()
