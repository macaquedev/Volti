import Foundation
import GRDB

/// Volti's single-target Copy Link forms. Query text is never a filesystem URL.
/// Matching and playback follow https://forscore.co/developers-automation/
enum LibraryLink: Hashable, Sendable {
    case score(String)
    case bookmark(path: String, title: String)
    case setlist(String)

    private static let endpoint = "volti://open"
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func links(for score: Score) -> [Self] {
        guard score.isBookmark else { return [.score(score.filename)] }
        guard score.isItemBookmark, let path = score.parentFilename else { return [] }
        return [.bookmark(path: path, title: score.title), .score(path)]
    }

    private static func valid(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !value.unicodeScalars.contains {
            $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0)
        }
    }

    private var parameters: [(String, String)]? {
        switch self {
        case .score(let filename), .bookmark(let filename, _):
            guard Self.valid(filename), filename.lowercased().hasSuffix(".pdf"), !filename.hasPrefix("."),
                  !filename.contains("/"), !filename.contains("\\") else { return nil }
            if case .bookmark(_, let title) = self {
                guard Self.valid(title) else { return nil }
                return [("path", filename), ("bookmark", title)]
            }
            return [("path", filename)]
        case .setlist(let title):
            return Self.valid(title) ? [("setlist", title)] : nil
        }
    }

    var url: URL? {
        guard let parameters else { return nil }
        var pairs = [String]()
        for (key, value) in parameters {
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
            pairs.append("\(key)=\(encoded)")
        }
        return URL(string: "\(Self.endpoint)?\(pairs.joined(separator: "&"))")
    }

    init?(_ url: URL) {
        // Split raw delimiters before decoding values once. Accept only the three
        // Copy Link forms, never extra parameters or a bookmark without its path.
        let parts = url.absoluteString.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
        guard url.baseURL == nil, parts.count == 2, parts[0].lowercased() == Self.endpoint else { return nil }
        let pairs = parts[1].split(separator: "&", maxSplits: 2, omittingEmptySubsequences: false)
        func value(_ pair: Substring, for key: String) -> String? {
            let fields = pair.split(separator: "=", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0] == key,
                  fields[1].rangeOfCharacter(from: CharacterSet(charactersIn: "#;")) == nil else { return nil }
            return fields[1].removingPercentEncoding
        }
        if pairs.count == 1, let title = value(pairs[0], for: "setlist") {
            self = .setlist(title)
        } else if let path = value(pairs[0], for: "path") {
            if pairs.count == 1 { self = .score(path) }
            else if pairs.count == 2, let title = value(pairs[1], for: "bookmark") {
                self = .bookmark(path: path, title: title)
            } else { return nil }
        } else { return nil }
        guard parameters != nil else { return nil }
    }

    enum Destination: Sendable {
        case score(Score, queue: PlaybackQueue<Score>?)
        case placeholder(SetlistPlayback)
    }

    private func match<Item>(_ value: String, in items: [Item], by key: KeyPath<Item, String>) -> Item? {
        for options: String.CompareOptions in [[], .caseInsensitive, [.caseInsensitive, .diacriticInsensitive]] {
            let matches = items.filter { $0[keyPath: key].compare(value, options: options) == .orderedSame }
            if !matches.isEmpty { return matches.count == 1 ? matches[0] : nil }
        }
        return nil
    }

    /// Bookmark links are exact and scoped to one physical document. A broken
    /// or ambiguous link must never open the entire parent as a fallback.
    fileprivate func bookmarkTarget(in db: Database) throws -> Score? {
        guard case .bookmark(let path, let title) = self,
              let ownerID = try Score.available.filter(Column("filename") == path).fetchOne(db)?.id else { return nil }
        let matches = try Score.availableEntries
            .filter(Column("parentScoreID") == ownerID && Column("title") == title)
            .limit(2).fetchAll(db)
        guard matches.count == 1, matches[0].isItemBookmark else { return nil }
        do { return try matches[0].currentDocument(in: db) }
        catch CocoaError.fileReadUnknown { return nil }
    }

    fileprivate func setlistTarget(in db: Database) throws -> Setlist? {
        guard case .setlist(let title) = self else { return nil }
        let lists = try Setlist.filter(Column("isFolder") == false).fetchAll(db)
        return match(title, in: lists, by: \.title)
    }

    fileprivate func resolve(in db: Database, currentQueue: PlaybackQueue<Score>?) throws -> Destination? {
        guard parameters != nil else { return nil }
        let scores = try Score.availableEntries.fetchAll(db)
        let byID = Dictionary(uniqueKeysWithValues: scores.compactMap { score in score.id.map { ($0, score) } })
        func destination(_ score: Score) -> Destination {
            .score(score, queue: currentQueue?.refreshed(playing: score, from: byID))
        }
        switch self {
        case .bookmark:
            return try bookmarkTarget(in: db).map(destination)
        case .score(let path):
            guard let score = match(path, in: scores.filter { !$0.isBookmark }, by: \.filename), score.id != nil else { return nil }
            return destination(score)
        case .setlist:
            guard let id = try setlistTarget(in: db)?.id else { return nil }
            let items = try SetlistItem.filter(Column("setlistID") == id)
                .order(Column("position"), Column("id")).fetchAll(db)
            guard let first = items.first,
                  let playback = SetlistPlayback(setlist: items, playing: first, resolve: { byID[$0] }) else { return nil }
            guard let queue = playback.scoreQueue else { return .placeholder(playback) }
            return .score(queue.current, queue: queue)
        }
    }
}

extension ScoreStore {
    /// A sheet can outlive a rename, replacement or duplicate in another window.
    nonisolated func linkURL(_ link: LibraryLink, from score: Score) throws -> URL? {
        try dbQueue.read { db in
            let current = try score.currentDocument(in: db)
            guard LibraryLink.links(for: current).contains(link) else { return nil }
            if case .bookmark = link, try link.bookmarkTarget(in: db)?.id != current.id { return nil }
            return link.url
        }
    }

    nonisolated func linkURL(_ link: LibraryLink, from list: Setlist) throws -> URL? {
        guard !list.isFolder, let id = list.id, link == .setlist(list.title) else { return nil }
        return try dbQueue.read { db in
            guard let current = try link.setlistTarget(in: db), current.id == id,
                  current.title == list.title,
                  current.createdAt == Date.fromDatabaseValue(list.createdAt.databaseValue) else { return nil }
            return link.url
        }
    }

    /// Resolve from one current snapshot even if the first LibraryModel observation has not arrived.
    func resolve(_ link: LibraryLink, currentQueue: PlaybackQueue<Score>?) async throws -> LibraryLink.Destination? {
        try await rescan()
        return try await dbQueue.read { try link.resolve(in: $0, currentQueue: currentQueue) }
    }
}
