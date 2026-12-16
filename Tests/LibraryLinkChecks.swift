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
    for name in [".pdf", "not.pdf.txt", "../A.pdf", "\\A.pdf", ".Missing/1", "a\n.pdf", "x\0.pdf", "/A.pdf"] {
        precondition(LibraryLink.score(name).url == nil)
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

func checkLibraryLinks() async throws {
    checkLinkEncoding()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let special = "Étude & Variations + 🎵.PDF"
    let local = folder.appendingPathComponent(special)
    try Data("first".utf8).write(to: local)
    // No observation or initial rescan yet. A cold open must find a real file.
    guard case .score(let first, nil) = try await store.resolve(.score(special), currentQueue: []) else {
        preconditionFailure("Cold score link")
    }
    let one = first.id!
    try Data("second".utf8).write(to: folder.appendingPathComponent("Finale.pdf"))
    guard case .score(let second, nil) = try await store.resolve(.score("FINALE.PDF"), currentQueue: [one]) else {
        preconditionFailure("Warm score link")
    }
    let two = second.id!
    let active = [two, one, two]
    guard case .score(let linked, let retained) = try await store.resolve(.score("etude & variations + 🎵.pdf"), currentQueue: active) else {
        preconditionFailure("Diacritic-insensitive path")
    }
    precondition(linked.id == one && retained?.compactMap(\.id) == active)
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO setlist (id, title, isFolder, createdAt) VALUES
                (1,'Concert & Café',0,CURRENT_TIMESTAMP), (2,'Concert & Café',1,CURRENT_TIMESTAMP),
                (3,'Solo',0,CURRENT_TIMESTAMP), (4,'SOLO',0,CURRENT_TIMESTAMP),
                (5,'Twin',0,CURRENT_TIMESTAMP), (6,'Twin',0,CURRENT_TIMESTAMP),
                (7,'Empty',0,CURRENT_TIMESTAMP), (8,'Intro',0,CURRENT_TIMESTAMP);
            INSERT INTO setlistItem (setlistID, scoreID, position) VALUES
                (1, ?, 2), (1, ?, 0), (1, ?, 1), (3, ?, 0), (4, ?, 0), (5, ?, 0), (6, ?, 0);
            INSERT INTO setlistItem (setlistID, placeholderTitle, position) VALUES (8, 'Interval', 0);
            """, arguments: [two, two, one, one, two, one, two])
    }
    guard case .score(let start, let lineup) = try await store.resolve(.setlist("concert & cafe"), currentQueue: [one]) else {
        preconditionFailure("Setlist link")
    }
    precondition(start.id == two && lineup?.compactMap(\.id) == active)
    guard case .score(let exact, _) = try await store.resolve(.setlist("Solo"), currentQueue: []),
          case .placeholder("Interval") = try await store.resolve(.setlist("Intro"), currentQueue: []) else {
        preconditionFailure("Exact match and first placeholder")
    }
    precondition(exact.id == one)
    for link in [LibraryLink.setlist("solo"), .setlist("Twin"), .setlist("Empty"), .setlist("Unknown"),
                 .score("Unknown.pdf"), .score("../Finale.pdf"), .setlist("' OR 1=1 --")] {
        let result = try await store.resolve(link, currentQueue: [])
        precondition(result == nil)
    }
    try FileManager.default.removeItem(at: local)
    let absent = try await store.resolve(.score(special), currentQueue: [one])
    let missingFirst = try await store.resolve(.setlist("Solo"), currentQueue: [])
    precondition(absent == nil && missingFirst == nil)
    print("PASS: cold and warm score links, ordered setlist queues, duplicates, ambiguity and absent files")
}
