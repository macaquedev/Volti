import Foundation

/// The database remains the only source of scores, pages and setlist contents.
/// This device-local cursor just identifies the occurrence to reopen.
struct SetlistResume: Codable, Equatable, Sendable {
    let setlistID: Int64
    private let createdAt: Date
    private let libraryID: Int64?
    private let occurrenceID: Int64
    private let score: PlaybackReference?
    let order: [Int64]?

    init?(_ playback: SetlistPlayback, list: Setlist, libraryID: Int64?, itemCount: Int) {
        guard let id = list.id, !list.isFolder, playback.setlistID == id else { return nil }
        self.setlistID = id
        self.createdAt = list.createdAt
        self.libraryID = libraryID
        occurrenceID = playback.currentSetlistItemID
        score = playback.scoreQueue.flatMap { PlaybackReference($0.current) }
        order = playback.savedOrder(itemCount: itemCount)
    }

    /// Pass the live items in manual order when no custom order was saved.
    func resolve(list: Setlist, libraryID: Int64?, items: [SetlistItem], scores: [Int64: Score]) -> SetlistPlayback? {
        guard self.libraryID == libraryID, setlistID == list.id, createdAt == list.createdAt, !list.isFolder,
              let row = items.first(where: { $0.id == occurrenceID }), row.setlistID == setlistID else { return nil }
        if let score {
            guard let current = score.resolve(in: scores), row.scoreID == current.id else { return nil }
        } else {
            guard row.scoreID == nil, row.placeholderTitle != nil else { return nil }
        }
        let visible: [SetlistItem]
        if let order {
            guard let live = items.occurrences(in: setlistID) else { return nil }
            visible = order.compactMap { live[$0] }
        } else {
            visible = items
        }
        return SetlistPlayback(setlist: visible, playing: row) { scores[$0] }
    }
}

/// Never included with shared documents or library backups. All windows share
/// one ordered writer, so a previous selection cannot land after a later one.
final class SetlistResumeFile: Sendable {
    static let local = SetlistResumeFile(url: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("last-setlist.plist"))
    private let queue = DispatchQueue(label: "Volti.SetlistResume")
    private let url: URL

    init(url: URL) { self.url = url }

    func read() -> SetlistResume? {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? PropertyListDecoder().decode(SetlistResume.self, from: data)
        }
    }

    func save(_ selection: SetlistResume?) {
        queue.async { [url] in
            guard let selection else {
                if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.removeItem(at: url) }
                return
            }
            do {
                let data = try PropertyListEncoder().encode(selection)
                if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
            } catch {
                // Discard a stale occurrence even if a new one cannot be saved.
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
