import Foundation
import GRDB

extension ScoreStore {
    static let trashFolder = ".RecentlyDeleted"
    static let trashRetention: TimeInterval = 7 * 24 * 60 * 60

    nonisolated var trashURL: URL { documentsURL.appendingPathComponent(Self.trashFolder, isDirectory: true) }

    func moveToTrash(_ score: Score) async throws {
        try await moveToTrash([score])
    }

    /// For a merge, also verify the published result before deleting any sources.
    func moveToTrash(_ scores: [Score], preserving result: Score? = nil) async throws {
        let files = scores + (result.map { [$0] } ?? [])
        guard result == nil || (scores.count > 1 && !files.contains(where: \.isBookmark)),
              Set(files.compactMap(\.id)).count == files.count else {
            throw CocoaError(.fileReadUnknown)
        }
        guard !scores.isEmpty else { return }
        let bookmarks = scores.filter(\.isBookmark)
        let sources = try files.filter { !$0.isBookmark }.map { try verifiedCopySource(for: $0) }
        try await scanner.trash(sources, count: scores.count - bookmarks.count, bookmarks: bookmarks, in: self)
    }

    func restoreFromTrash(_ score: Score) async throws {
        try await scanner.movingFiles(in: self) { db, move in
            let name = try Self.trashName(score, in: db)
            let source = try self.verifiedURL(score)
            let reserved = try Score.reservedFilenames(in: db)
            let destination = self.uniqueDestination(for: name, reserving: reserved)
            try move(source, destination)
            let file = try DiskFile(url: destination)
            try db.execute(
                sql: """
                    UPDATE score SET filename = ?, deletedAt = NULL, modifiedAt = ?,
                        fileIdentity = ?, fileChange = ? WHERE id = ?
                    """,
                arguments: [file.name, file.modified, file.identity, file.change, score.id])
            guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// Require the exact trash generation. An earlier alert may still contain
    /// the same ID and filename after a restore and a subsequent deletion.
    private static func trashName(_ score: Score, in db: Database) throws -> String {
        guard !score.isBookmark, let id = score.id, let deleted = score.deletedAt,
              let current = try Score.fetchOne(db, key: id), !current.isBookmark, current.deletedAt == deleted,
              current.filename == score.filename, current.sha256 == score.sha256,
              current.legacyPDFLength == score.legacyPDFLength, current.missingFilename == nil else { throw CocoaError(.fileReadUnknown) }
        return try score.originalTrashFilename()
    }

    private nonisolated func verifiedURL(_ score: Score) throws -> URL {
        let file = try DiskFile(url: fileURL(for: score))
        try verifyBytes(of: score, file: file)
        return file.url
    }

    /// Verify the physical file before mutation. Recheck its identity in the transaction.
    func verifiedCopySource(for score: Score) throws -> CopySource {
        try Task.checkCancellation()
        let source = try CopySource(score, store: self, offset: 0)
        try verifyBytes(of: score, file: source.file)
        return source
    }

    nonisolated func verifyBytes(of score: Score, file: DiskFile) throws {
        guard !score.isBookmark else { throw CocoaError(.fileReadUnknown) }
        try pdfSource(for: score).verify(digest: FileHash.sha256(of: file.url))
        guard try DiskFile(url: file.url) == file else { throw CocoaError(.fileReadUnknown) }
    }

    func delete(_ score: Score) async throws {
        if score.isBookmark {
            try await moveToTrash(score)
            return
        }
        try await permanentlyRemove(score) { db in
            _ = try Self.trashName(score, in: db)
        }
    }

    /// Stage the file under a unique hidden name. A database failure must
    /// leave both the original bytes and all dependent records recoverable.
    func permanentlyRemove(_ score: Score, validate: @Sendable (Database) throws -> Void) async throws {
        guard !score.isBookmark else { throw CocoaError(.fileReadUnknown) }
        let staged = documentsURL.appendingPathComponent(".purge-\(UUID().uuidString)")
        try await scanner.movingFiles(in: self) { db, move in
            try validate(db)
            try move(self.verifiedURL(score), staged)
            try DropboxDismissal.remember(score, in: db)
            guard try score.delete(db) else { throw CocoaError(.fileWriteUnknown) }
        }
        try FileManager.default.removeItem(at: staged)
    }

    func deletePermanently(_ scores: [Score]) async throws {
        // Recently Deleted owns only physical trash generations. Reject a mixed or
        // stale selection before removing its first file. Each move rechecks it.
        try await dbQueue.read { db in
            for score in scores { _ = try Self.trashName(score, in: db) }
        }
        for score in scores { try await delete(score) }
    }

    func purgeExpiredTrash(now: Date = Date()) async throws {
        let cutoff = now.addingTimeInterval(-Self.trashRetention)
        try await dbQueue.write { db in try CropBackup.purgeExpired(in: db, now: now) }
        let expired = try await dbQueue.read { db in
            try Score.filter(Column("bookmarkID") == nil && Column("deletedAt") < cutoff).fetchAll(db)
        }
        var failure: Error?
        for score in expired {
            try Task.checkCancellation()
            do { try await delete(score) }
            catch { failure = error }
        }
        if let failure { throw failure }
    }

    func updateTempo(_ tempo: Int, for score: Score) throws {
        try updateAudioSetting(for: score) { $0.tempo = tempo }
    }

    /// Called on release, so a second gesture or window switch cannot
    /// overtake the first commit while a task is waiting for the store.
    nonisolated func updatePitchSetting(_ setting: PitchPipeSetting, for score: Score) throws {
        try updateAudioSetting(for: score) { $0.pitchSetting = setting.rawValue }
    }

    private nonisolated func updateAudioSetting(for score: Score, change: (inout Score) -> Void) throws {
        try dbQueue.write { db in
            // Several changes can arrive before the observer catches up.
            var current = try score.currentDocument(in: db)
            if try current.updateChanges(db, modify: change), db.changesCount != 1 {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    func setFirstPageNumber(_ number: Int, for score: Score) throws {
        try dbQueue.write { db in
            let current = try score.currentDocument(in: db)
            guard current.firstPageNumber != number else { return }
            guard current.firstPageNumber == score.firstPageNumber else { throw ReaderStorage.Conflict.score }
            try db.execute(sql: "UPDATE score SET firstPageNumber = ? WHERE id = ?", arguments: [number, current.id])
            guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// Only a title edit can rename a PDF. A rating change must not rename an
    /// unrelated path, even when its existing title and filename differ.
    @discardableResult
    func save(_ scores: [Score], originals: [Score], renamePDFs: Bool = true,
              libraryEdits: LibraryEdits? = nil, setlistEdits: SetlistMembershipEdits? = nil) async throws -> [Score] {
        try await saveMetadata(scores, originals: originals, renamePDFs: renamePDFs, libraryEdits: libraryEdits,
                               setlistEdits: setlistEdits, csv: nil).saved
    }

    /// A CSV matched physical filenames in one visible library. Even All Libraries
    /// (activeID == nil) must still be selected when committing the batch.
    private struct CSVScope: Sendable {
        let activeID: Int64?
        var groups: [Int64: CSVItemGroup] = [:]
        var removals: [Score] = []
        static let fields: Set<String> = ["title", "composer", "genres", "tags", "labels", "reference",
                                          "rating", "difficulty", "durationSeconds", "tempo", "musicalKey"]

        /// A confirmed Item is the virtual score plus its marker. Reject any
        /// other records a cascade would erase, including setlist occurrences.
        func validateRemovals(in db: Database) throws {
            guard !removals.isEmpty else { return }
            let references = try Row.fetchAll(db, sql: """
                SELECT m.name AS owner, f."from" AS field, lower(f."table") AS target
                FROM sqlite_master m JOIN pragma_foreign_key_list(m.name) f
                WHERE m.type = 'table' AND lower(f."table") IN ('score', 'pagebookmark')
                """)
            for item in removals {
                guard let id = item.id, let marker = item.bookmarkID, let parent = item.parentScoreID,
                      try item.currentDocument(in: db) == item else { throw CollectionsStore.BookmarkError.stale }
                // Bookmark creation mirrors the parent's grants. A child-only
                // assignment in any other library must survive this import.
                guard try Int.fetchOne(db, sql: """
                    SELECT libraryID FROM library_score WHERE itemID = ?
                    EXCEPT SELECT libraryID FROM library_score WHERE itemID = ?
                    """, arguments: [id, parent]) == nil else { throw CollectionsStore.BookmarkError.stale }
                for row in references {
                    let table: String = row["owner"], column: String = row["field"], target: String = row["target"]
                    if table == "library_score" && column == "itemID" { continue }
                    if table == "score" && column == "bookmarkID" { continue }
                    let query = "SELECT 1 FROM \(table.quotedDatabaseIdentifier) WHERE \(column.quotedDatabaseIdentifier) = ? LIMIT 1"
                    guard try Int.fetchOne(db, sql: query, arguments: [target == "score" ? id : marker]) == nil
                    else { throw CollectionsStore.BookmarkError.stale }
                }
            }
        }
    }

    func saveCSV(_ edits: [Score], originals: [Score], activeID: Int64?, renamePDFs: Bool) async throws -> Int {
        let ids = Set(edits.compactMap(\.id))
        let matched = originals.filter { $0.id.map(ids.contains) == true }
        guard ids.count == edits.count, matched.count == edits.count,
              ids == Set(matched.compactMap(\.id)) else { throw ReaderStorage.Conflict.score }
        return try await saveMetadata(edits, originals: matched, renamePDFs: renamePDFs, libraryEdits: nil,
                                      setlistEdits: nil, csv: CSVScope(activeID: activeID)).changed
    }

    /// Full-schema imports describe Items only for explicitly matched physical rows.
    /// Pages have no end marker and are never part of this snapshot.
    private struct CSVItemGroup: Sendable {
        let parent: Score
        var originals: [Score] = []
        var additions: [Score] = []

        func validate(_ id: Int64, in db: Database) throws {
            guard try parent.currentDocument(in: db).pageCount == parent.pageCount
            else { throw CollectionsStore.BookmarkError.stale }
            // Include dormant Items omitted by the reader. Missing even one
            // invalidates the caller's view of the parent's complete Item set.
            let items = try PageBookmark.filter(Column("scoreID") == id && Column("endPage") != nil).fetchAll(db)
            let byBookmark = Dictionary(grouping: originals, by: \.bookmarkID)
            guard items.count == originals.count,
                  Set(originals.compactMap(\.id)).count == originals.count
            else { throw CollectionsStore.BookmarkError.stale }
            var titles = Set<Data>()
            for item in items {
                guard let matches = byBookmark[item.id], matches.count == 1, let original = matches.first,
                      original.title.utf8.elementsEqual(item.title.utf8),
                      original.bookmarkStart == item.startPage, original.bookmarkEnd == item.endPage,
                      titles.insert(Data(item.title.utf8)).inserted,
                      try original.currentDocument(in: db).title.utf8.elementsEqual(item.title.utf8)
                else { throw CollectionsStore.BookmarkError.stale }
            }
            for draft in additions {
                guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      titles.insert(Data(draft.title.utf8)).inserted,
                      let start = draft.bookmarkStart, let end = draft.bookmarkEnd,
                      PageBookmark.isValidRange(start: start, end: end, pageCount: parent.pageCount)
                else { throw CollectionsStore.BookmarkError.invalidRange }
            }
        }

        func insertItems(_ id: Int64, in db: Database) throws {
            for draft in additions {
                try Task.checkCancellation()
                guard let start = draft.bookmarkStart else { throw CollectionsStore.BookmarkError.invalidRange }
                var item = PageBookmark(id: nil, scoreID: id, title: draft.title, startPage: start,
                                        endPage: draft.bookmarkEnd, createdAt: Date())
                try item.insert(db)
                guard let key = item.id,
                      let original = try Score.availableEntries.filter(Column("bookmarkID") == key).fetchOne(db),
                      original.parentScoreID == id, original.bookmarkStart == start, original.bookmarkEnd == draft.bookmarkEnd
                else { throw CollectionsStore.BookmarkError.stale }
                // The trigger owns identity, paper and membership. Use only CSV
                // metadata from the template, never its parent's page numbering.
                var edited = original
                edited.copyMetadata(from: draft)
                edited.firstPageNumber = original.firstPageNumber
                try edited.updateChanges(db, from: original)
                guard let saved = try Score.fetchOne(db, key: original.id),
                      try CSVScope.fields.isDisjoint(with: edited.databaseChanges(from: saved).keys)
                else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    func saveCSV(_ edits: [Score], originals: [Score], activeID: Int64?, renamePDFs: Bool,
                 matchedParentIDs previewed: Set<Int64>, additions: [Score], removals: [Score],
                 confirmedRemovalIDs: Set<Int64>) async throws -> Int {
        let ids = Set(edits.compactMap(\.id))
        guard ids.count == edits.count else { throw ReaderStorage.Conflict.score }
        // A full export may mention the whole library. Rehash just the documents
        // affected by an edit, including unchanged parents of changed Items.
        let matchedParentIDs = Set((edits + additions + removals).compactMap(\.documentID))
        guard matchedParentIDs.isSubset(of: previewed) else { throw ReaderStorage.Conflict.score }
        var scope = CSVScope(activeID: activeID)
        for score in originals {
            guard let id = score.id, matchedParentIDs.contains(id) else { continue }
            guard !score.isBookmark, scope.groups[id] == nil else { throw ReaderStorage.Conflict.score }
            scope.groups[id] = CSVItemGroup(parent: score)
        }
        guard scope.groups.count == matchedParentIDs.count else { throw ReaderStorage.Conflict.score }
        for score in originals where score.isItemBookmark {
            if let parent = score.parentScoreID { scope.groups[parent]?.originals.append(score) }
        }
        for draft in additions {
            guard draft.id == nil, draft.bookmarkID == nil, let parent = draft.parentScoreID,
                  matchedParentIDs.contains(parent) else { throw CollectionsStore.BookmarkError.stale }
            scope.groups[parent]?.additions.append(draft)
        }
        let removed = Set(removals.compactMap(\.id))
        guard removed.count == removals.count, removed == confirmedRemovalIDs, ids.isDisjoint(with: removed)
        else { throw CollectionsStore.BookmarkError.stale }
        for item in removals {
            guard item.isItemBookmark, let parent = item.parentScoreID, let group = scope.groups[parent],
                  group.originals.contains(item) else { throw CollectionsStore.BookmarkError.stale }
        }
        scope.removals = removals
        let targets = ids.union(matchedParentIDs)
        let matched = originals.filter { $0.id.map(targets.contains) == true }
        guard matched.count == targets.count, Set(matched.compactMap(\.id)) == targets
        else { throw ReaderStorage.Conflict.score }
        let physical = edits.filter { !$0.isBookmark }
        guard physical.allSatisfy({ $0.id.map(matchedParentIDs.contains) == true })
        else { throw ReaderStorage.Conflict.score }
        // An unchanged parent still needs one verified source, but counts zero.
        let unchanged = matched.filter { !$0.isBookmark && $0.id.map(ids.contains) == false }
        let ordered = physical + unchanged + edits.filter(\.isBookmark)
        return try await saveMetadata(ordered, originals: matched, renamePDFs: renamePDFs, libraryEdits: nil,
                                      setlistEdits: nil, csv: scope).changed
    }

    private func saveMetadata(_ scores: [Score], originals: [Score], renamePDFs: Bool,
                              libraryEdits: LibraryEdits?, setlistEdits: SetlistMembershipEdits?,
                              csv: CSVScope?) async throws -> (saved: [Score], changed: Int) {
        let previous = Dictionary(originals.compactMap { score in score.id.map { ($0, score) } },
                                  uniquingKeysWith: { first, _ in first })
        let edits = try scores.map { score -> (id: Int64, original: Score, edited: Score, source: CopySource?, rename: Bool) in
            guard let id = score.id, let original = previous[id], original.filename == score.filename,
                  original.bookmarkID == score.bookmarkID, original.parentScoreID == score.parentScoreID,
                  original.parentFilename == score.parentFilename, original.parentAddedAt == score.parentAddedAt else {
                throw CocoaError(.fileReadUnknown)
            }
            if let csv, original.isBookmark {
                guard original.isItemBookmark, score.isItemBookmark, let parent = original.parentScoreID,
                      csv.groups[parent] != nil, original.title.utf8.elementsEqual(score.title.utf8)
                else { throw CollectionsStore.BookmarkError.stale }
            }
            let rename = renamePDFs && score.requiresPDFRename(from: original)
            let source = (csv != nil && !original.isBookmark) || rename ? try verifiedCopySource(for: original) : nil
            return (id, original, score, source, rename)
        }

        return try await scanner.movingFiles(in: self) { db, move in
            if let csv {
                try CollectionsStore.requireActiveLibrary(csv.activeID, in: db)
                for edit in edits where !edit.original.isBookmark {
                    guard try CollectionsStore.restrictedBookmarkIDs(for: edit.id, in: db) == nil
                    else { throw ReaderStorage.Conflict.score }
                }
                for (id, group) in csv.groups { try group.validate(id, in: db) }
                try csv.validateRemovals(in: db)
            }
            // Apply against the original documents before any rename. If a later
            // field conflicts, the database and all file moves roll back together.
            // Check the entire bookmark snapshot before a parent rename can propagate to it.
            for (_, original, edited, _, _) in edits where original.isBookmark {
                _ = try original.currentDocument(in: db)
                guard original.pageCount == edited.pageCount, original.sha256 == edited.sha256,
                      original.legacyPDFLength == edited.legacyPDFLength, original.addedAt == edited.addedAt,
                      original.deletedAt == edited.deletedAt, original.missingFilename == edited.missingFilename
                else { throw ReaderStorage.Conflict.score }
                if original.bookmarkStart != edited.bookmarkStart || original.bookmarkEnd != edited.bookmarkEnd {
                    // An empty end converts an Item to a single Page at its start.
                    guard original.isItemBookmark, let start = edited.bookmarkStart,
                          let parentID = original.parentScoreID, let parent = try Score.fetchOne(db, key: parentID),
                          PageBookmark.isValidRange(start: start, end: edited.bookmarkEnd, pageCount: parent.pageCount)
                    else { throw ReaderStorage.Conflict.score }
                }
            }
            var removals: [Int64] = []
            if let setlistEdits, !setlistEdits.changes.isEmpty {
                for edit in edits where !edit.original.isBookmark { _ = try edit.original.currentDocument(in: db) }
                removals = try CollectionsStore.stageMembership(setlistEdits, scoreIDs: edits.map(\.id), in: db)
            }
            try libraryEdits?.apply(in: db, scores: originals)
            // Library removal may already have deleted some of these exact IDs.
            if !removals.isEmpty { _ = try SetlistItem.deleteAll(db, keys: removals) }
            var destinations: ScoreDestinations?
            var changed = 0
            let saved = try edits.map { id, original, edited, source, rename in
                // A title can change without a file move, including when the
                // new title is already the PDF stem. Validate every draft here.
                guard let live = try source?.current(in: db, store: self) ?? Score.fetchOne(db, key: id),
                      live.bookmarkID == original.bookmarkID,
                      live.sha256 == original.sha256, live.addedAt == Date.fromDatabaseValue(original.addedAt.databaseValue)
                else { throw ReaderStorage.Conflict.score }
                let midiChanged = !edited.hasSameStoredMIDI(as: original)
                let audioChanged = edited.audioData != original.audioData
                if midiChanged || audioChanged {
                    guard !live.isDeleted, live.missingFilename == nil else { throw ReaderStorage.Conflict.score }
                    if midiChanged && !live.hasSameStoredMIDI(as: original) { throw MIDIStorage.Conflict.score }
                    if audioChanged {
                        guard live.audioData == original.audioData else { throw ScoreTrack.conflict }
                        _ = try ScoreTrack.decode(edited.audioData)
                    }
                }
                let fields: Set<String>
                if csv != nil {
                    fields = Set(try original.databaseChanges(from: edited).keys)
                    let allowed = original.isBookmark ? CSVScope.fields.union(["bookmarkStart", "bookmarkEnd"]) : CSVScope.fields
                    guard fields.isSubset(of: allowed) else { throw ReaderStorage.Conflict.score }
                    // Another writer may already have applied every requested field.
                    if try fields.isDisjoint(with: edited.databaseChanges(from: live).keys) { return live }
                } else {
                    fields = []
                }
                if live != original, edited != original {
                    // GRDB returns the values from its argument. Compare only
                    // columns changed by both writers, allowing equal results.
                    let proposed = try original.databaseChanges(from: edited)
                    let concurrent = try original.databaseChanges(from: live)
                    for (field, value) in proposed {
                        if let saved = concurrent[field], saved != value {
                            throw CocoaError(.fileWriteUnknown, userInfo: [
                                NSLocalizedDescriptionKey: "This score’s metadata changed. Reopen Info to see the saved values."
                            ])
                        }
                    }
                }
                var updated = edited
                if rename, let source, live.title != edited.title {
                    let file = try self.movePDF(source.file, id: id, to: edited.titleFilename,
                                                destinations: &destinations, in: db, move: move)
                    updated.filename = file.name
                    updated.modifiedAt = file.modified
                    updated.fileIdentity = file.identity
                    updated.fileChange = file.change
                }
                // A rescan or reader may have updated other fields since editing began.
                try updated.updateChanges(db, from: original)
                guard let saved = try Score.fetchOne(db, key: id) else { throw CocoaError(.fileReadUnknown) }
                if csv != nil {
                    guard saved.filename == updated.filename,
                          try fields.isDisjoint(with: updated.databaseChanges(from: saved).keys)
                    else { throw CocoaError(.fileWriteUnknown) }
                    changed += 1
                }
                return saved
            }
            if let csv {
                for (id, group) in csv.groups {
                    try group.insertItems(id, in: db)
                    changed += group.additions.count
                }
                for item in csv.removals {
                    guard let marker = item.bookmarkID, try PageBookmark.deleteOne(db, key: marker),
                          try Score.fetchOne(db, key: item.id) == nil
                    else { throw CollectionsStore.BookmarkError.stale }
                    changed += 1
                }
            }
            return (saved, changed)
        }
    }

    private nonisolated func movePDF(_ file: DiskFile, id: Int64, to name: String,
                                     destinations: inout ScoreDestinations?, in db: Database,
                                     move: (URL, URL) throws -> Void) throws -> DiskFile {
        var source = file.url
        if name.caseInsensitiveCompare(file.name) == .orderedSame {
            // Free just this name on case-insensitive volumes. The intermediate
            // move participates in the same rollback as the final destination.
            source = documentsURL.appendingPathComponent(".rename-\(UUID().uuidString)")
            try move(file.url, source)
            destinations = try ScoreDestinations(directory: documentsURL, reserving: Score.reservedFilenames(in: db, excluding: id))
        } else if destinations == nil {
            destinations = try ScoreDestinations(directory: documentsURL, reserving: Score.reservedFilenames(in: db))
        }
        guard let target = destinations?.reserve(name, keeping: file.name) else { throw CocoaError(.fileWriteUnknown) }
        if source == target { return file }
        try move(source, target)
        let moved = try DiskFile(url: target)
        guard moved.identity == file.identity else { throw CocoaError(.fileReadUnknown) }
        return moved
    }

    func toggleFlag(on score: Score, page: Int) throws {
        try dbQueue.write { db in
            let current = try score.currentDocument(in: db)
            guard let scoreID = current.documentID, current.documentRange.contains(page) else {
                throw CocoaError(.fileReadUnknown)
            }
            let existing = try PageFlag.filter(Column("scoreID") == scoreID && Column("page") == page).fetchOne(db)
            if let existing {
                _ = try existing.delete(db)
            } else {
                var flag = PageFlag(id: nil, scoreID: scoreID, page: page, createdAt: Date())
                try flag.insert(db)
            }
        }
    }

    enum FlagError: LocalizedError {
        case stale
        var errorDescription: String? { "The flags or library changed. Select the flags again." }
    }

    /// Capture the actual flags and document generations when the user requests
    /// deletion. A pending confirmation must not be retargeted by a library refresh.
    struct FlagDeletion: Sendable {
        let flags: [PageFlag]
        let activeID: Int64?
        private let documents: [Int64: AnnotationDocument]

        init(_ flags: [PageFlag], activeID: Int64?, scoresByID: [Int64: Score]) {
            self.flags = flags
            self.activeID = activeID
            var documents: [Int64: AnnotationDocument] = [:]
            for id in Set(flags.map(\.scoreID)) {
                guard let score = scoresByID[id], score.id == id, !score.isBookmark else { continue }
                documents[id] = AnnotationDocument(scoreID: id, sha256: score.sha256, addedAt: score.addedAt)
            }
            self.documents = documents
        }

        fileprivate func validateParents(_ ids: Set<Int64>, in db: Database) throws {
            let parents = Score.available.filter(ids.contains(Column("id")))
                .select(Column("id"), Column("sha256"), Column("addedAt"))
            let rows = try Row.fetchAll(db, parents)
            guard rows.count == ids.count else { throw FlagError.stale }
            for row in rows {
                let id: Int64 = row["id"]
                let live = AnnotationDocument(scoreID: id, sha256: row["sha256"], addedAt: row["addedAt"])
                guard documents[id] == live else { throw FlagError.stale }
            }
            guard let activeID else { return }
            // Match LibraryModel.visible. A live child assignment exposes the
            // physical document's flags, without granting access to its siblings.
            let visible = Score.availableEntries
                .filter(ids.contains(Column("id")) || ids.contains(Column("parentScoreID")))
                .filter(sql: "id IN (SELECT itemID FROM library_score WHERE libraryID = ?)", arguments: [activeID])
                .select(sql: "COALESCE(parentScoreID, id)")
            guard try Set(Int64.fetchAll(db, visible)) == ids else { throw FlagError.stale }
        }
    }

    func deleteFlags(_ request: FlagDeletion) throws {
        let flags = request.flags
        guard !flags.isEmpty else { return }
        guard Set(flags.compactMap(\.id)).count == flags.count else { throw FlagError.stale }
        try dbQueue.write { db in
            do { try CollectionsStore.requireActiveLibrary(request.activeID, in: db) }
            catch CollectionsStore.ItemError.stale { throw FlagError.stale }
            // Each parent may bind twice, plus the library and page count.
            let width = max(1, (db.maximumStatementArgumentCount - 2) / 2)
            for start in stride(from: 0, to: flags.count, by: width) {
                let batch = flags[start...].prefix(width)
                let ids = batch.compactMap(\.id)
                let current = try PageFlag.fetchAll(db, keys: ids)
                guard Set(current) == Set(batch) else { throw FlagError.stale }
                try request.validateParents(Set(batch.map(\.scoreID)), in: db)
                guard try PageFlag.deleteAll(db, keys: ids) == ids.count else { throw FlagError.stale }
            }
        }
    }
}

extension Score {
    func originalTrashFilename() throws -> String {
        guard !isBookmark, let id, deletedAt != nil, missingFilename == nil else { throw CocoaError(.fileReadUnknown) }
        let prefix = "\(ScoreStore.trashFolder)/\(id)-"
        let name = String(filename.dropFirst(prefix.count))
        guard filename.hasPrefix(prefix), name == (name as NSString).lastPathComponent,
              (name as NSString).pathExtension.lowercased() == "pdf" else { throw CocoaError(.fileReadUnknown) }
        return name
    }

    func requiresPDFRename(from original: Score) -> Bool {
        !original.isBookmark && original.title != title && original.filename != titleFilename
    }

    var titleFilename: String {
        let stem = title.components(separatedBy: CharacterSet(charactersIn: "/").union(.controlCharacters))
            .joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return GeneratedPDF.filename(stem: stem, extension: "pdf")
    }

    static func reservedFilenames(in db: Database, excluding id: Int64? = nil) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: """
            SELECT COALESCE(missingFilename, filename) FROM score
            WHERE bookmarkID IS NULL AND deletedAt IS NULL AND id IS NOT ?
            """, arguments: [id]))
    }

    mutating func copyMetadata(from other: Score) {
        title = other.title
        composer = other.composer
        genres = other.genres
        tags = other.tags
        labels = other.labels
        reference = other.reference
        rating = other.rating
        difficulty = other.difficulty
        durationSeconds = other.durationSeconds
        tempo = other.tempo
        musicalKey = other.musicalKey
        firstPageNumber = other.firstPageNumber
    }
}

extension ScoreScanner {
    // Keep directory enumeration out of the interval between a move and its
    // possible reversal. A scan already in progress retries on changed rows.
    func trash(_ sources: [CopySource], count: Int, bookmarks: [Score], in store: ScoreStore) throws {
        if count > 0 { try FileManager.default.createDirectory(at: store.trashURL, withIntermediateDirectories: true) }
        try movingFiles(in: store) { db, move in
            let current = try sources.map { try $0.current(in: db, store: store) }
            let parents = Set(current.prefix(count).compactMap(\.id))
            for entry in bookmarks {
                let live = try entry.currentDocument(in: db)
                guard let parent = live.parentScoreID, let bookmark = live.bookmarkID,
                      live.title == entry.title else { throw ReaderStorage.Conflict.score }
                // When the parent is also selected, keep its bookmarks recoverable on restore.
                guard !parents.contains(parent) else { continue }
                try CollectionsStore.requireBookmarkAccess(to: parent, editing: [bookmark], in: db)
                try db.execute(sql: """
                    DELETE FROM pageBookmark WHERE id = ? AND scoreID = ? AND title = ?
                        AND startPage = ? AND endPage IS ?
                    """, arguments: [bookmark, parent, live.title, live.bookmarkStart, live.bookmarkEnd])
                guard db.changesCount == 1 else { throw ReaderStorage.Conflict.score }
            }
            let now = Date()
            for score in current.prefix(count) {
                guard let id = score.id else { throw CocoaError(.fileReadUnknown) }
                let name = "\(id)-\(score.filename)"
                try move(store.fileURL(for: score), store.trashURL.appendingPathComponent(name))
                try DropboxDismissal.remember(score, in: db)
                try db.execute(
                    sql: "UPDATE score SET filename = ?, deletedAt = ? WHERE id = ?",
                    arguments: ["\(ScoreStore.trashFolder)/\(name)", now, id])
                guard db.changesCount == 1 else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    func movingFiles<T: Sendable>(
        in store: ScoreStore, _ body: @Sendable (Database, (URL, URL) throws -> Void) throws -> T
    ) throws -> T {
        var moved: [(original: URL, destination: URL)] = []
        let manager = FileManager.default
        do {
            return try store.dbQueue.write { db in
                let result = try body(db) { original, destination in
                    try Task.checkCancellation()
                    try manager.moveItem(at: original, to: destination)
                    moved.append((original, destination))
                }
                try Task.checkCancellation()
                return result
            }
        } catch {
            // A deferred constraint can fail at COMMIT, after every move.
            var unrestored: [String] = []
            for entry in moved.reversed() {
                do { try manager.moveItem(at: entry.destination, to: entry.original) }
                catch { unrestored.append(entry.destination.lastPathComponent) }
            }
            if !unrestored.isEmpty {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Could not reverse file moves for: \(unrestored.joined(separator: ", "))",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw error
        }
    }
}
