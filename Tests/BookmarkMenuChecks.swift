import Foundation

extension MetadataChecks {
    @MainActor static func checkBookmarkMenu(_ parent: Score) {
        let menu = BookmarksMenuState()
        precondition(menu.segment == .bookmarks && menu.layout == .list && menu.sort == .title)
        menu.layout = .grid
        menu.segment = .flags
        precondition(menu.layout == .list)
        menu.layout = .grid
        menu.segment = .indexes
        precondition(menu.tocSort == .page && menu.layout == .list)
        menu.segment = .bookmarks
        precondition(menu.layout == .grid && menu.sort == .title)

        let item = PageBookmark(id: 1, scoreID: 1, title: "Z Item", startPage: 1, endPage: 2, createdAt: Date())
        let page = PageBookmark(id: 2, scoreID: 1, title: "A Page", startPage: 3, endPage: nil, createdAt: Date())
        var document = parent
        document.id = item.scoreID
        var child = document
        child.id = 42
        child.parentScoreID = document.id
        child.parentAddedAt = document.addedAt
        child.bookmarkID = item.id
        child.bookmarkStart = item.startPage
        child.bookmarkEnd = item.endPage
        let tail = PageBookmark(id: 3, scoreID: 1, title: "Tail", startPage: 3, endPage: 3, createdAt: Date())
        var single = child
        single.id = 43
        single.bookmarkID = tail.id
        single.bookmarkStart = tail.startPage
        single.bookmarkEnd = tail.endPage
        let onlyItems = ScoreDeletion([child, single])
        precondition(onlyItems.fileCount == 0 && onlyItems.permanentCount == 2)
        precondition(onlyItems.message.contains("permanently") && !onlyItems.message.contains("7 days"))
        let parentSelected = ScoreDeletion([child, document, single])
        precondition(parentSelected.fileCount == 1 && parentSelected.permanentCount == 0)
        precondition(!parentSelected.message.contains("permanently") && parentSelected.message.contains("7 days"))
        precondition(parentSelected.message == ScoreDeletion([document]).message)
        var unrelated = document
        unrelated.id = 99
        let mixed = ScoreDeletion([unrelated, child])
        precondition(mixed.fileCount == 1 && mixed.permanentCount == 1)
        precondition(mixed.message.contains("permanently") && mixed.message.contains("7 days"))
        precondition(mixed.message == ScoreDeletion([child, unrelated]).message)
        print("PASS: deletion warnings distinguish standalone bookmarks, selected parents and mixed selections")

        func editor(_ rows: [PageBookmark]) -> BookmarksMenuState.Editor? {
            menu.editor(for: rows, in: document) { $0 == tail ? single : child }
        }
        guard case .metadata(let targets)? = editor([tail]), targets == [single],
              case .metadata(let batch)? = editor([tail, item]), batch == [single, child],
              case .card(let destination)? = editor([page]), destination == page
        else { preconditionFailure("Wrong bookmark editor") }
        var anotherPage = page
        anotherPage.id = 4
        precondition(menu.canEdit([item]) && menu.canEdit([page]) && menu.canEdit([item, tail]))
        for batch in [[item, page], [page, item], [page, anotherPage]] {
            precondition(!menu.canEdit(batch) && editor(batch) == nil)
        }
        var selection = ScoreSelection()
        selection.toggle(page.id)
        precondition(selection.completeSelection(in: [item, page]) == [page])
        selection.toggle(item.id)
        precondition(selection.completeSelection(in: [item, page]) == [page, item])
        precondition(selection.completeSelection(in: [page]) == nil)
        precondition(selection.completeSelection(in: [page, page]) == nil)
        selection.subtract([2])
        precondition(selection.completeSelection(in: [page, item]) == [item])
        selection.selectAll([item, page])
        precondition(selection.completeSelection(in: [page, item]) == [item, page])
        precondition(editor([]) == nil && editor([item, item]) == nil)
        precondition(menu.editor(for: [tail, item], in: document) { $0 == tail ? single : nil } == nil)
        child.sha256 += "-replaced"
        precondition(editor([tail, item]) == nil)

        var first = parent, second = parent
        first.composer = "Test Composer"
        first.tempo = 110
        second.tempo = 70
        first.id = 1
        second.id = 2
        var membership: [Int64: [String]] = [:]
        func visible(_ query: String = "") -> [PageBookmark] {
            let active = ScoreFilter(rules: menu.filter, setlistTitlesByScore: membership)
            return menu.visible([item, page], query: query, ignoreArticles: false, filter: active) { $0 == item ? first : second }
        }
        precondition(visible() == [page, item] && visible("ITEM") == [item])
        menu.sort = .page
        precondition(visible() == [item, page])
        menu.sort = .tempo
        precondition(visible() == [page, item])
        second.tempo = nil
        precondition(visible() == [item, page])
        first.tempo = nil
        precondition(visible() == [item, page])
        let composer = FilterClause(category: .composers, values: ["Test Composer"], rule: .contains)
        menu.filter = SetlistContentFilter(clauses: [composer])
        precondition(visible() == [item] && visible("Page").isEmpty)
        menu.filter = SetlistContentFilter(clauses: [.init(category: .setlists, values: ["Night"], rule: .contains)])
        membership = [1: ["Night"]]
        precondition(visible() == [item])
        membership = [2: ["Night"]]
        precondition(visible() == [page])
        menu.filter = SetlistContentFilter()
        precondition(visible() == [item, page])
        print("PASS: independent bookmark layouts, title, page, tempo, Find and entry filters")
    }
}
