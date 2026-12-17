import Foundation
import GRDB

private func checkLinkEncoding() {
    let piece = "Étude 2 & 3 = #1 + 50% 👩‍🎤.PDF"
    let list = "  Café / 東京? &setlist=other# + %2F  "
    for link in [LibraryLink.score(piece), .setlist(list), .score("O'Brien & Sons; a=b?.pdf")] {
        let encoded = link.url!
        precondition(LibraryLink(encoded) == link)
        precondition(!encoded.absoluteString.contains("&") && !encoded.absoluteString.contains("+"))
        precondition(!encoded.absoluteString.contains(" ") && encoded.fragment == nil)
    }
    precondition(LibraryLink.score("A + B.pdf").url?.absoluteString == "volti://open?path=A%20%2B%20B.pdf")
    precondition(LibraryLink(URL(string: "VOLTI://OPEN?path=A+B.pdf")!) == .score("A+B.pdf"))
    precondition(LibraryLink(URL(string: "volti://open?setlist=A%26path%3DB.pdf")!) == .setlist("A&path=B.pdf"))
    precondition(LibraryLink(URL(string: "volti://open?setlist=%252F")!) == .setlist("%2F"))
    let item = LibraryLink.bookmark(path: piece, title: list)
    let encoded = item.url!
    precondition(LibraryLink(encoded) == item && encoded.absoluteString.filter { $0 == "&" }.count == 1)
    precondition(LibraryLink.bookmark(path: "J.pdf", title: "Part A & B").url?.absoluteString ==
                 "volti://open?path=J.pdf&bookmark=Part%20A%20%26%20B")
    for query in ["bookmark=A", "bookmark=A&path=B.pdf", "setlist=X&bookmark=A",
                  "path=J.pdf&bookmark", "path=J.pdf&bookmark=", "path=J.pdf&bookmark=%20",
                  "path=J.pdf&bookmark=A&bookmark=B", "path=J.pdf&bookmark=A&path=X.pdf",
                  "path=J.pdf&bookmark=A&", "path=J.pdf&&bookmark=A", "path=J.pdf&bookmark=%FF",
                  "path=J.pdf&bookmark=%00", "path=J.pdf&bookmark=%0A", "path=J.pdf&bookmark=A#x",
                  "path=J.pdf&bookmark=A=B", "path=J.pdf&bookmark=A;path=X.pdf"] {
        if let url = URL(string: "volti://open?" + query) { precondition(LibraryLink(url) == nil, query) }
    }
    for name in [".pdf", "not.pdf.txt", "../A.pdf", "\\A.pdf", ".Missing/1", "a\n.pdf", "x\0.pdf", "/A.pdf"] {
        precondition(LibraryLink.score(name).url == nil)
        precondition(LibraryLink.bookmark(path: name, title: "Item").url == nil)
    }
    for raw in [
        "volti://dropbox-auth?code=ok", "https://open?path=A.pdf", "file:///A.pdf",
        "volti://open:443?path=A.pdf", "volti://x@open?path=A.pdf", "volti://open/?path=A.pdf",
        "volti://open", "volti://open?path", "volti://open?path=", "volti://open?setlist=%20",
        "volti://open?path=A.pdf&path=B.pdf", "volti://open?path=A.pdf&setlist=List",
        "volti://open?path=A.pdf#fragment", "volti://open?path=A.pdf?", "volti://open?path=A.pdf&",
        "volti://open?path=A.pdf;path=B.pdf", "volti://open?path=A%00.pdf", "volti://open?setlist=%0D%0A",
        "volti://open?path=..%2FA.pdf", "volti://open?path=%2e%2e%5cA.pdf", "volti://open?path=%2FA.pdf",
        "volti://open?path=file%3A%2F%2FA.pdf", "volti://open?path=%FF.pdf", "volti://open?score=A"
    ] {
        if let url = URL(string: raw) { precondition(LibraryLink(url) == nil, raw) }
    }
    print("PASS: exact link encoding, Unicode, punctuation, literal percent, callback isolation and invalid input")
}

private func checkBookmarkLinks(_ store: ScoreStore, first: Score, second: Score) async throws {
    let path = first.filename
    let link = LibraryLink.bookmark(path: path, title: "Item")
    let page = try await store.dbQueue.write { db in
        try db.execute(sql: """
            INSERT INTO pageBookmark (scoreID, title, startPage, endPage, createdAt) VALUES
                (?, 'Item', 0, 0, CURRENT_TIMESTAMP), (?, 'Item', 0, 0, CURRENT_TIMESTAMP),
                (?, 'Page', 0, NULL, CURRENT_TIMESTAMP), (?, 'Hidden', 3, 4, CURRENT_TIMESTAMP)
            """, arguments: [first.id, second.id, first.id, first.id])
        return try Score.availableEntries.filter(Column("title") == "Page").fetchOne(db)!
    }
    guard case .score(let item, nil) = try await store.resolve(link, currentQueue: nil) else {
        preconditionFailure("Item in correct parent")
    }
    precondition(item.isItemBookmark && item.parentScoreID == first.id && item.id != first.id)
    precondition(LibraryLink.links(for: page).isEmpty && LibraryLink.links(for: first) == [.score(path)])
    precondition(LibraryLink.links(for: item) == [link, .score(path)])
    let copied = try store.linkURL(link, from: item)
    let parent = try store.linkURL(.score(path), from: item)
    precondition(copied == link.url && parent == LibraryLink.score(path).url)
    let physical = try store.linkURL(.score(path), from: first)
    let wrong = try store.linkURL(.score(second.filename), from: first)
    let pageLink = try store.linkURL(.score(path), from: page)
    var staleScore = first
    staleScore.addedAt.addTimeInterval(-60)
    precondition(physical == parent && wrong == nil && pageLink == nil)
    precondition((try? store.linkURL(.score(path), from: staleScore)) == nil)
    let playing = PlaybackQueue([first, item, second], playing: item)
    guard case .score(let reopened, let retained?) = try await store.resolve(link, currentQueue: playing) else {
        preconditionFailure("Lost queue on Item link")
    }
    precondition(reopened.id == item.id && retained.current.id == item.id)
    for bad in [LibraryLink.bookmark(path: path, title: "Page"), .bookmark(path: path, title: "item"),
                .bookmark(path: path, title: "Hidden"), .bookmark(path: path.uppercased(), title: "Item"),
                .bookmark(path: path, title: "Missing"), .bookmark(path: item.filename, title: "Item")] {
        let result = try await store.resolve(bad, currentQueue: playing)
        precondition(result == nil)
    }
    try await store.dbQueue.write { db in
        try db.execute(sql: """
            INSERT INTO pageBookmark (scoreID, title, startPage, endPage, createdAt)
            VALUES (?, 'Item', 0, 0, CURRENT_TIMESTAMP)
            """, arguments: [first.id])
    }
    let duplicate = try await store.resolve(link, currentQueue: playing)
    let ambiguous = try store.linkURL(link, from: item)
    precondition(duplicate == nil && ambiguous == nil)
    try await store.dbQueue.write { db in
        try db.execute(sql: "UPDATE pageBookmark SET title = 'Renamed' WHERE id = ?", arguments: [item.bookmarkID])
    }
    let stale = try store.linkURL(link, from: item)
    precondition(stale == nil)
    print("PASS: Item and parent links, Page exclusion, duplicate names, hidden ranges, stale copy and exact scope")
}

private func checkSetlistLinkCopies(_ store: ScoreStore) async throws {
    let lists = try await store.dbQueue.read { db in try Setlist.order(Column("id")).fetchAll(db) }
    func copy(_ list: Setlist) throws -> URL? {
        try store.linkURL(.setlist(list.title), from: list)
    }
    let concert = try copy(lists[0]), folder = try copy(lists[1]), twin = try copy(lists[4])
    precondition(concert == LibraryLink.setlist("Concert & Café").url && folder == nil && twin == nil)
    let solo = try copy(lists[2])
    precondition(solo == LibraryLink.setlist("Solo").url)
    var replaced = lists[2]
    replaced.createdAt.addTimeInterval(-60)
    let stale = try copy(replaced)
    precondition(stale == nil)
    // The old title is unique again, but only the other list now owns it.
    try await store.dbQueue.write { db in
        try db.execute(sql: "UPDATE setlist SET title = 'Renamed' WHERE id = 5")
    }
    let old = try copy(lists[4]), remaining = try copy(lists[5])
    precondition(old == nil && remaining == LibraryLink.setlist("Twin").url)
    print("PASS: copy checks distinguish duplicates, folders, exact case, stale generation and reused titles")
}

func checkLibraryLinks() async throws {
    checkLinkEncoding()
    await checkWindowFocus()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let special = "Étude & Variations + 🎵.PDF"
    let local = folder.appendingPathComponent(special)
    try Data("first".utf8).write(to: local)
    // No observation or initial rescan yet. A cold open must find a real file.
    guard case .score(let first, nil) = try await store.resolve(.score(special), currentQueue: nil) else {
        preconditionFailure("Cold score link")
    }
    let one = first.id!
    try Data("second".utf8).write(to: folder.appendingPathComponent("Finale.pdf"))
    guard case .score(let second, nil) = try await store.resolve(.score("FINALE.PDF"), currentQueue: PlaybackQueue([first], playing: first)) else {
        preconditionFailure("Warm score link")
    }
    let two = second.id!
    try await checkBookmarkLinks(store, first: first, second: second)
    let active = [two, one, two]
    guard case .score(let linked, let retained) = try await store.resolve(.score("etude & variations + 🎵.pdf"), currentQueue: PlaybackQueue([second, first, second], playing: second)) else {
        preconditionFailure("Diacritic-insensitive path")
    }
    precondition(linked.id == one && retained?.entries.compactMap(\.item.id) == active)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO setlist (id, title, isFolder, createdAt) VALUES
                (1,'Concert & Café',0,CURRENT_TIMESTAMP), (2,'Concert & Café',1,CURRENT_TIMESTAMP),
                (3,'Solo',0,CURRENT_TIMESTAMP), (4,'SOLO',0,CURRENT_TIMESTAMP),
                (5,'Twin',0,CURRENT_TIMESTAMP), (6,'Twin',0,CURRENT_TIMESTAMP),
                (7,'Empty',0,CURRENT_TIMESTAMP), (8,'Intro',0,CURRENT_TIMESTAMP);
            INSERT INTO setlistItem (setlistID, scoreID, position) VALUES
                (1, ?, 2), (1, ?, 0), (1, ?, 1), (3, ?, 0), (4, ?, 0), (5, ?, 0), (6, ?, 0);
            INSERT INTO setlistItem (setlistID, placeholderTitle, position) VALUES (8, 'Interval', 0), (8, 'Pause', 1);
            """, arguments: [two, two, one, one, two, one, two])
    }
    guard case .score(let start, let lineup) = try await store.resolve(.setlist("concert & cafe"), currentQueue: PlaybackQueue([first], playing: first)) else {
        preconditionFailure("Setlist link")
    }
    precondition(start.id == two && lineup?.entries.compactMap(\.item.id) == active)
    let rows = try await queue.read { db in
        try SetlistItem.filter(Column("setlistID") == 1).order(Column("position")).fetchAll(db)
    }
    guard let lineup, let last = lineup.moved(by: 2) else { preconditionFailure("Duplicate queue") }
    precondition(lineup.highlights(second, setlistItemID: rows[0].id))
    precondition(!last.highlights(second) && !last.highlights(second, setlistItemID: rows[0].id))
    precondition(last.highlights(second, setlistItemID: rows[2].id))
    precondition(!last.highlights(first, setlistItemID: rows[2].id))
    let library = PlaybackQueue([], playing: second)
    precondition(library.highlights(second) && !library.highlights(second, setlistItemID: rows[2].id))
    guard case .score(_, let repeated?) = try await store.resolve(.score(second.filename), currentQueue: last)
    else { preconditionFailure("Lost current occurrence following a score link") }
    precondition(repeated.index == 2 && repeated.highlights(second, setlistItemID: rows[2].id))

    try checkWindowOccurrences(score: second, first: rows[0], last: rows[2])
    let window = ReaderWindowRequest(last, startPage: 2)!
    precondition(window != ReaderWindowRequest(last, startPage: 2))
    let saved = try JSONEncoder().encode(window)
    let restored = try JSONDecoder().decode(ReaderWindowRequest.self, from: saved)
    precondition(restored == window && restored.startPage == 2)
    let complete = restored.resolve(in: [one: first, two: second], items: rows)
    precondition(complete?.index == 2 && complete?.currentSetlistItemID == rows[2].id)
    var changed = second
    changed.title = "Updated"
    let remaining = restored.resolve(in: [two: changed], items: rows)
    precondition(remaining?.index == 1 && remaining?.currentSetlistItemID == rows[2].id)
    precondition(remaining?.current.title == "Updated")
    precondition(restored.resolve(in: [one: first], items: rows) == nil)
    changed.sha256 += "replacement"
    precondition(restored.resolve(in: [two: changed], items: rows) == nil)
    changed = second
    changed.missingFilename = second.filename
    precondition(restored.resolve(in: [two: changed], items: rows) == nil)
    changed = second
    changed.deletedAt = Date()
    precondition(restored.resolve(in: [two: changed], items: rows) == nil)
    let single = ReaderWindowRequest(library, startPage: nil)!.resolve(in: [two: second], items: [])
    precondition(single?.current.id == two && single?.entries.isEmpty == true)
    print("PASS: window restoration, distinct identity, repeated rows, stale replacement and missing scores")

    let shortened = last.refreshed(playing: second, from: [two: second])
    precondition(shortened?.index == 1 && shortened?.currentSetlistItemID == rows[2].id)
    let placeholder = SetlistItem(id: 98, setlistID: 1, placeholderTitle: "Pause", position: 0)
    let missing = SetlistItem(id: 99, setlistID: 1, scoreID: 999, position: 1)
    let filtered = [placeholder, rows[2], missing, rows[0]]
    let visible = PlaybackQueue<Score>(setlist: filtered, playing: rows[2]) { $0 == two ? second : nil }
    precondition(visible?.index == 0 && visible?.entries.count == 2)
    let history = [visible]
    let copy = visible?.moved(by: 1)
    precondition(copy?.highlights(second, setlistItemID: rows[0].id) == true)
    precondition(history[0]?.highlights(second, setlistItemID: rows[2].id) == true)
    precondition(copy?.moved(by: -1)?.highlights(second, setlistItemID: rows[2].id) == true)
    precondition(PlaybackQueue<Score>(setlist: filtered, playing: rows[1]) { _ in second } == nil)
    precondition(PlaybackQueue<Score>(setlist: filtered, playing: placeholder) { _ in second } == nil)
    print("PASS: library vs setlist highlights, duplicate rows, turns, history, filtered order and stale selection")
    guard case .score(let exact, _) = try await store.resolve(.setlist("Solo"), currentQueue: nil),
          case .placeholder(let intro) = try await store.resolve(.setlist("Intro"), currentQueue: nil) else {
        preconditionFailure("Exact match and first placeholder")
    }
    precondition(exact.id == one)
    precondition(intro.scoreQueue == nil && intro.title == "Interval" && intro.moved(by: 1)?.title == "Pause")
    precondition(intro.moved(by: 2) == nil)
    for link in [LibraryLink.setlist("solo"), .setlist("Twin"), .setlist("Empty"), .setlist("Unknown"),
                 .score("Unknown.pdf"), .score("../Finale.pdf"), .setlist("' OR 1=1 --")] {
        let result = try await store.resolve(link, currentQueue: nil)
        precondition(result == nil)
    }
    try await checkSetlistLinkCopies(store)
    try FileManager.default.removeItem(at: local)
    let absent = try await store.resolve(.score(special), currentQueue: PlaybackQueue([first], playing: first))
    let missingItem = try await store.resolve(.bookmark(path: special, title: "Item"), currentQueue: nil)
    precondition(missingItem == nil)
    let missingFirst = try await store.resolve(.setlist("Solo"), currentQueue: nil)
    precondition(absent == nil && missingFirst == nil)
    print("PASS: cold and warm score links, ordered setlist queues, duplicates, ambiguity and absent files")
}

@MainActor
private func checkWindowFocus() {
    final class Window { var drafts: Set<Int64> = [] }
    let registry = WindowSessions<Window>()
    let main = Window()
    var other: Window? = Window()
    registry.update(main, active: true)
    registry.update(other!, active: true)
    precondition(registry.focused === other)
    registry.update(main, active: false)
    precondition(registry.focused === other && registry.all.count == 2)
    main.drafts = [4, 8]
    precondition(registry.conflicts(with: other!, editing: [1, 8], drafts: { $0.drafts }))
    precondition(!registry.conflicts(with: other!, editing: [1], drafts: { $0.drafts }))
    precondition(!registry.conflicts(with: main, editing: [4], drafts: { $0.drafts }))
    main.drafts = []
    precondition(!registry.conflicts(with: other!, editing: [1, 8], drafts: { $0.drafts }))
    registry.update(main, active: true)
    precondition(registry.focused === main && registry.all.count == 2)
    registry.update(other!, active: true)
    other = nil
    precondition(registry.focused === main && registry.all.count == 1)
    registry.update(main, active: false)
    precondition(registry.focused == nil && registry.all.count == 1)
    registry.remove(main)
    precondition(registry.all.isEmpty)
    print("PASS: focused scene routing, overlapping drafts, inactivity, release and disconnection")
}

private func checkWindowOccurrences(score: Score, first: SetlistItem, last: SetlistItem) throws {
    let cue = SetlistItem(id: 88, setlistID: first.setlistID, placeholderTitle: "Private Cue", position: 4)
    let hidden = SetlistItem(id: 89, setlistID: first.setlistID, placeholderTitle: "Not selected", position: 5)
    let visible = [last, cue, first]
    let live = [first, last, hidden, cue]
    let scores = [score.id!: score]
    let queue = PlaybackQueue<Score>(setlist: visible, playing: last) { scores[$0] }!
    // Now Playing presents scored entries only. Selecting the second one
    // must retain both its occurrence and the pause that precedes it.
    let selected = PlaybackQueue(entries: queue.entries, at: 1, setlistOrder: queue.setlistOrder)!
    let chosen = selected.setlistPlayback?.refreshed(from: scores, items: live)
    precondition(chosen?.highlights(first) == true && chosen?.moved(by: -1)?.highlights(cue) == true)
    let bytes = try JSONEncoder().encode(ReaderWindowRequest(selected, startPage: 3)!)
    precondition(!String(decoding: bytes, as: UTF8.self).contains("Private Cue"))
    let request = try JSONDecoder().decode(ReaderWindowRequest.self, from: bytes)
    let restored = request.resolve(in: scores, items: live)!.setlistPlayback!
    precondition(restored.highlights(first) && restored.moved(by: 1) == nil)
    precondition(restored.moved(by: -1)?.highlights(cue) == true && restored.moved(by: -2)?.highlights(last) == true)
    precondition(request.resolve(in: scores, items: [last, cue]) == nil)
    var replacement = first
    replacement.setlistID += 1
    precondition(request.resolve(in: scores, items: [replacement, last, cue]) == nil)
    var filled = cue
    filled.placeholderTitle = nil
    filled.scoreID = score.id
    let filtered = request.resolve(in: scores, items: [first, last, filled])
    precondition(filtered?.setlistPlayback?.moved(by: -1)?.highlights(last) == true)
    var newer = score
    newer.addedAt.addTimeInterval(1)
    precondition(request.resolve(in: [score.id!: newer], items: live) == nil)
    newer = score
    newer.legacyPDFLength = 1
    precondition(request.resolve(in: [score.id!: newer], items: live) == nil)
    print("PASS: restored mixed occurrence order and Now Playing selection, hidden, missing and replaced rows")
}
