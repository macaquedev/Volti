import Foundation
import GRDB

/// Volti's single-target Copy Link forms. Query text is never a filesystem URL.
/// Matching and playback follow https://forscore.co/developers-automation/
enum LibraryLink: Equatable, Sendable {
    case score(String)
    case setlist(String)

    private static let endpoint = "volti://open"
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private var parameter: (key: String, value: String)? {
        let key: String, value: String
        switch self {
        case .score(let filename):
            guard filename.lowercased().hasSuffix(".pdf"), !filename.hasPrefix("."),
                  !filename.contains("/"), !filename.contains("\\") else { return nil }
            (key, value) = ("path", filename)
        case .setlist(let title):
            (key, value) = ("setlist", title)
        }
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0)
              }) else { return nil }
        return (key, value)
    }

    var url: URL? {
        guard let (key, value) = parameter,
              let encoded = value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) else { return nil }
        return URL(string: "\(Self.endpoint)?\(key)=\(encoded)")
    }

    init?(_ url: URL) {
        // Match the whole authority and exactly one argument. Decode its value once,
        // after checking delimiters, so an encoded '&' or '=' stays part of the name.
        let parts = url.absoluteString.split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
        guard url.baseURL == nil, parts.count == 2, parts[0].lowercased() == Self.endpoint else { return nil }
        let pair = parts[1].split(separator: "=", maxSplits: 2, omittingEmptySubsequences: false)
        guard pair.count == 2, pair[1].rangeOfCharacter(from: CharacterSet(charactersIn: "&#;")) == nil,
              let value = pair[1].removingPercentEncoding else { return nil }
        switch pair[0] {
        case "path": self = .score(value)
        case "setlist": self = .setlist(value)
        default: return nil
        }
        guard parameter != nil else { return nil }
    }

    enum Destination: Sendable {
        case score(Score, queue: [Score]?)
        case placeholder(String)
    }

    private func match<Item>(_ value: String, in items: [Item], by key: KeyPath<Item, String>) -> Item? {
        for options: String.CompareOptions in [[], .caseInsensitive, [.caseInsensitive, .diacriticInsensitive]] {
            let matches = items.filter { $0[keyPath: key].compare(value, options: options) == .orderedSame }
            if !matches.isEmpty { return matches.count == 1 ? matches[0] : nil }
        }
        return nil
    }

    fileprivate func resolve(in db: Database, currentQueue: [Int64]) throws -> Destination? {
        guard parameter != nil else { return nil }
        let scores = try Score.available.fetchAll(db)
        let byID = Dictionary(uniqueKeysWithValues: scores.compactMap { score in score.id.map { ($0, score) } })
        switch self {
        case .score(let path):
            guard let score = match(path, in: scores, by: \.filename), let id = score.id else { return nil }
            let queue = currentQueue.contains(id) ? currentQueue.compactMap { byID[$0] } : nil
            return .score(score, queue: queue)
        case .setlist(let title):
            let lists = try Setlist.filter(Column("isFolder") == false).fetchAll(db)
            guard let id = match(title, in: lists, by: \.title)?.id else { return nil }
            let items = try SetlistItem.filter(Column("setlistID") == id)
                .order(Column("position"), Column("id")).fetchAll(db)
            guard let first = items.first else { return nil }
            if let title = first.placeholderTitle, first.scoreID == nil { return .placeholder(title) }
            guard let scoreID = first.scoreID, let score = byID[scoreID] else { return nil }
            let queue = items.compactMap { item in item.scoreID.flatMap { byID[$0] } }
            return .score(score, queue: queue)
        }
    }
}

extension ScoreStore {
    /// Resolve from one current snapshot even if the first LibraryModel observation has not arrived.
    func resolve(_ link: LibraryLink, currentQueue: [Int64]) async throws -> LibraryLink.Destination? {
        try await rescan()
        return try await dbQueue.read { try link.resolve(in: $0, currentQueue: currentQueue) }
    }
}
