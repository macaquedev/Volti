import Foundation
import GRDB

/// Writes a portable catalog to `Documents/Volti Library.json`. Scores use filenames
/// and pages are 1-based. The native annotation model stays in the library database.
///
/// ```
/// {
///   "format": "Volti Library", "version": 1,
///   "setlists": [{"name": "Evensong", "folder": "Services/Advent",
///                 "items": [{"file": "Sumsion in G.pdf"}, {"placeholder": "Anthem TBC"},
///                           {"bookmark": {"file": "Sumsion in G.pdf", "title": "Nunc", "page": 5, "endPage": 8}}]}],
///   "scores": {"Sumsion in G.pdf": {"rating": 4, "difficulty": 2, "key": "G major", "tempo": 72,
///              "labels": ["Choir"], "reference": "", "durationSeconds": 300,
///              "bookmarks": [{"title": "Nunc", "page": 5, "endPage": 8}]}}
/// }
/// ```
actor LibrarySidecar {
    static let filename = "Volti Library.json"

    private let dbQueue: DatabaseQueue
    private let url: URL
    private var observation: AnyDatabaseCancellable?
    private var debounceTask: Task<Void, Never>?
    private static let debounce: Duration = .seconds(3)

    init(dbQueue: DatabaseQueue, documentsURL: URL) {
        self.dbQueue = dbQueue
        url = documentsURL.appendingPathComponent(Self.filename)
    }

    func start() {
        guard observation == nil else { return }
        let region = [Table("score"), Table("setlist"), Table("setlistItem"), Table("pageBookmark")]
        observation = DatabaseRegionObservation(tracking: region).start(
            in: dbQueue,
            onError: { error in DebugLog.write("library sidecar observation failed: \(error.localizedDescription)") },
            onChange: { [weak self] _ in Task { await self?.schedule() } })
        schedule()
    }

    private func schedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            await self?.write()
        }
    }

    private func write() async {
        do {
            let data = try await dbQueue.read { db in try Self.document(db) }
            if (try? Data(contentsOf: url)) == data { return }
            try data.write(to: url, options: .atomic)
        } catch {
            DebugLog.write("library sidecar not written: \(error.localizedDescription)")
        }
    }

    static func document(_ db: Database) throws -> Data {
        let scores = try Score.availableEntries.fetchAll(db)
        let scoresByID = Dictionary(uniqueKeysWithValues: scores.compactMap { score in score.id.map { ($0, score) } })
        let setlists = try Setlist.order(Column("position"), Column("id")).fetchAll(db)
        let byID = Dictionary(uniqueKeysWithValues: setlists.compactMap { setlist in setlist.id.map { ($0, setlist) } })
        let items = Dictionary(grouping: try SetlistItem.order(Column("position"), Column("id")).fetchAll(db), by: \.setlistID)
        let bookmarks = Dictionary(grouping: try PageBookmark.order(Column("startPage"), Column("id")).fetchAll(db), by: \.scoreID)

        // Shorter PDF revisions keep the original bookmarks in SQLite. Only
        // publish ranges that exist in this revision, using one-based pages.
        func bookmark(_ title: String, start: Int, end: Int?, in parent: Score) -> [String: Any]? {
            let last = end ?? start
            guard !parent.isBookmark, start <= last, parent.documentRange.contains(start),
                  parent.documentRange.contains(last) else { return nil }
            var mark: [String: Any] = ["title": title, "page": start + 1]
            if let end { mark["endPage"] = end + 1 }
            return mark
        }

        func folderPath(_ setlist: Setlist) -> String? {
            var names: [String] = []
            var parent = setlist.parentID.flatMap { byID[$0] }
            while let folder = parent, names.count < 32 {
                names.insert(folder.title, at: 0)
                parent = folder.parentID.flatMap { byID[$0] }
            }
            return names.isEmpty ? nil : names.joined(separator: "/")
        }

        let setlistEntries: [[String: Any]] = setlists.filter { !$0.isFolder }.map { setlist in
            var entry: [String: Any] = ["name": setlist.title]
            if let folder = folderPath(setlist) { entry["folder"] = folder }
            entry["items"] = (setlist.id.flatMap { items[$0] } ?? []).compactMap { item -> [String: Any]? in
                if let scoreID = item.scoreID, let score = scoresByID[scoreID] {
                    guard score.isBookmark else { return ["file": score.filename] }
                    // Keep the file nested so a reader unaware of ranges cannot open the entire PDF.
                    guard let parentID = score.parentScoreID, let parent = scoresByID[parentID],
                          let start = score.physicalPage(forRelativePage: 0),
                          var mark = bookmark(score.title, start: start, end: score.bookmarkEnd, in: parent)
                    else { return nil }
                    mark["file"] = parent.filename
                    return ["bookmark": mark]
                }
                if let placeholder = item.placeholderTitle { return ["placeholder": placeholder] }
                return nil
            }
            return entry
        }

        var scoreEntries: [String: Any] = [:]
        for score in scores where !score.isBookmark {
            var entry: [String: Any] = ["title": score.title]
            if !score.composerList.isEmpty { entry["composers"] = score.composerList }
            if !score.genreList.isEmpty { entry["genres"] = score.genreList }
            if !score.tagList.isEmpty { entry["tags"] = score.tagList }
            if let first = score.firstPageNumber { entry["firstPageNumber"] = first }
            if score.rating != 0 { entry["rating"] = score.rating }
            if score.difficulty != 0 { entry["difficulty"] = score.difficulty }
            if let key = score.musicalKey, !key.isEmpty { entry["key"] = key }
            if let tempo = score.tempo { entry["tempo"] = tempo }
            if !score.labelList.isEmpty { entry["labels"] = score.labelList }
            if let reference = score.reference, !reference.isEmpty { entry["reference"] = reference }
            if let duration = score.durationSeconds { entry["durationSeconds"] = duration }
            let marks = (score.id.flatMap { bookmarks[$0] } ?? []).compactMap { row in
                bookmark(row.title, start: row.startPage, end: row.endPage, in: score)
            }
            if !marks.isEmpty { entry["bookmarks"] = marks }
            scoreEntries[score.filename] = entry
        }

        let document: [String: Any] = [
            "format": "Volti Library", "version": 1, "setlists": setlistEntries, "scores": scoreEntries,
        ]
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    }
}
