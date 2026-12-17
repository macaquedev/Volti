import Foundation
import GRDB

// Stand in for the UIKit windows. The restore lock, transaction and
// distribution of committed page state are production code.
@MainActor final class AppServices {
    let store: ScoreStore
    let library: AppModel
    var removing = Set<Int64>()
    var readers: [ReaderModel] = []

    init(store: ScoreStore, app: AppModel) {
        self.store = store
        library = app
    }
}

@MainActor final class AppModel {
    let original: Score
    var busy = false
    let store: ScoreStore
    let libraryAccess = LibraryAccess()
    var panel: Panel?
    var editingItems = false
    var navigationGeneration: UInt64 = 0
    var errorMessage: String?
    var opened: Score?
    init(_ score: Score, store: ScoreStore) {
        original = score
        self.store = store
    }
    func score(id: Int64) -> Score? { original.id == id ? original : nil }
    func canEdit(_ ids: Set<Int64>) -> Bool { !busy && ids == [original.id!] }
    func finishEdits(to scores: [Score]) async throws { precondition(scores.first?.id == original.id) }
}

@MainActor final class ReaderModel {
    let score: Score
    struct Annotations { let document: AnnotationDocument }
    let annotations: Annotations?
    var saved: ReaderStorage.Pages?
    init(_ score: Score, hash: String? = nil) {
        self.score = score
        annotations = score.documentID.map { id in
            Annotations(document: AnnotationDocument(scoreID: id, sha256: hash ?? score.sha256, addedAt: score.documentAddedAt))
        }
    }
    func accept(_ pages: ReaderStorage.Pages) { saved = pages }
}

@MainActor
func checkCropRecovery() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("J.pdf")
    let original = fixturePDF("J", pages: 2)
    try original.write(to: url)
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    try await store.rescan()
    let score = try await queue.write { db in
        try db.execute(sql: """
            UPDATE score SET pageCount = 2, tags = 'Practice';
            INSERT INTO annotationLayer(scoreID, name, createdAt) SELECT id, title, CURRENT_TIMESTAMP FROM score;
            INSERT INTO annotationDrawing(layerID, page, data) SELECT id, 0, X'0102' FROM annotationLayer;
            """)
        return try Score.fetchOne(db)!
    }
    let id = score.id!, storage = ReaderStorage(dbQueue: queue)
    let app = AppModel(score, store: store), services = AppServices(store: store, app: app)
    let live = ReaderModel(score), tab = ReaderModel(score), stale = ReaderModel(score, hash: "other")
    var item = score
    item.id = id + 100
    item.bookmarkID = 1
    item.parentScoreID = id
    item.parentAddedAt = score.addedAt
    item.bookmarkStart = 1
    item.bookmarkEnd = 1
    item.pageCount = 1
    let bookmark = ReaderModel(item)
    item.parentAddedAt = score.addedAt.addingTimeInterval(1)
    let staleBookmark = ReaderModel(item)
    services.readers = [live, tab, stale, bookmark, staleBookmark]
    func backups() async throws -> [CropBackup] { try await queue.read { try CropBackup.available($0) } }
    func crop(_ before: PageAdjustments, _ after: PageAdjustments) throws {
        _ = try storage.commit(.crop(from: before, to: after), scoreID: id, sha256: score.sha256)
    }
    func reject(_ backup: CropBackup, keepBoth: Bool = true) async {
        do {
            try await services.restoreCropBackup(backup, keepBoth: keepBoth, from: app)
            preconditionFailure("Invalid recovery succeeded")
        } catch { precondition(services.removing.isEmpty) }
    }
    let empty = PageAdjustments()
    var first = empty
    first.crops[0] = CGRect(x: 0.1, y: -0.1, width: 0.8, height: 1.2)
    first.angles[0] = 2.5
    try crop(empty, first)
    let initial = try await backups()[0]
    try await store.restoreCropBackup(initial, keepBoth: false)
    let blank = try await storage.loadPages(scoreID: id)
    precondition(blank.adjustments.isEmpty)
    try crop(empty, first)
    let older = try await backups()[0]
    precondition(older.daysRemaining(at: older.createdAt) == 7)
    precondition(older.daysRemaining(at: older.createdAt.addingTimeInterval(6 * 86400)) == 1)
    var second = first
    second.angles[0] = -4
    try crop(first, second)
    let latest = try await backups()[0]
    try crop(second, second)
    await reject(older)
    do {
        try await store.deleteCropBackups([latest, older])
        preconditionFailure("Stale selection deleted a newer revision")
    } catch ReaderStorage.Conflict.score {}
    let unchanged = try await backups()
    precondition(unchanged == [latest] && latest.id != older.id)
    app.busy = true
    await reject(latest)
    app.busy = false
    try await queue.write { db in try db.execute(sql: "UPDATE score SET sha256 = 'different'") }
    let hiddenUntilRescan = try await backups()
    precondition(hiddenUntilRescan.isEmpty)
    await reject(latest)
    try await queue.write { db in try db.execute(sql: "UPDATE score SET sha256 = ?", arguments: [score.sha256]) }
    try Data("replacement".utf8).write(to: url)
    await reject(latest, keepBoth: false)
    await reject(latest)
    try original.write(to: url)

    // Fail the commit after the file move, then retry with the same snapshot.
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE rejectRestore (scoreID INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER fail AFTER DELETE ON cropBackup BEGIN INSERT INTO rejectRestore VALUES (-1); END;
            """)
    }
    await reject(latest)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    let afterFailure = try await storage.loadPages(scoreID: id)
    precondition(files.filter { $0.hasSuffix(".pdf") } == ["J.pdf"] && afterFailure.adjustments == second)
    precondition(live.saved == nil && bookmark.saved == nil)
    try await queue.write { db in
        try db.execute(sql: """
            DROP TRIGGER fail;
            UPDATE pageCrop SET split = 0.5;
            INSERT INTO pageButton(scoreID,page,x,y,action,value,label,isRing)
                SELECT id,0,0,0,'note','Practice','!',0 FROM score;
            INSERT INTO pageLink(scoreID,fromPage,fromX,fromY,toPage,toX,toY)
                SELECT id,0,0,0,1,1,1 FROM score;
            """)
    }
    try await services.restoreCropBackup(latest, keepBoth: true, from: app)
    let clone = try await queue.read { db in try Score.filter(Column("filename") == "J 2.pdf").fetchOne(db)! }
    first.splits[0] = 0.5
    second.splits[0] = 0.5
    let copy = try await storage.loadPages(scoreID: clone.id!)
    precondition(copy.adjustments == second && clone.tags == "Practice")
    precondition(copy.buttons.first?.scoreID == clone.id && copy.buttons.first?.id != live.saved?.buttons.first?.id)
    precondition(copy.links.count == 1 && copy.links[0].scoreID == clone.id)
    precondition(live.saved?.adjustments == first && tab.saved?.adjustments == first && stale.saved == nil)
    precondition(bookmark.saved?.adjustments == first && staleBookmark.saved == nil)
    let drawings = try await queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotationDrawing") }
    let bytes = try Data(contentsOf: store.fileURL(for: clone))
    let remaining = try await backups()
    precondition(remaining.isEmpty && drawings == 2 && bytes == original)

    var uncropped = first
    uncropped.uncrop(0)
    try crop(first, uncropped)
    let restore = try await backups()[0]
    try await services.restoreCropBackup(restore, keepBoth: false, from: app)
    let restored = try await storage.loadPages(scoreID: id)
    let source = try Data(contentsOf: url)
    precondition(restored.adjustments == first && source == original)
    try crop(first, uncropped)
    try await store.deleteCropBackups(backups())
    let afterDelete = try await storage.loadPages(scoreID: id)
    precondition(afterDelete.adjustments == uncropped)
    try crop(uncropped, first)
    let expired = try await backups()[0]
    let cutoff = expired.createdAt.addingTimeInterval(7 * 86400)
    let hidden = try await queue.read { try CropBackup.available($0, now: cutoff) }
    precondition(hidden.isEmpty && expired.daysRemaining(at: cutoff) == 0)
    try await queue.write { db in try db.execute(sql: "UPDATE cropBackup SET createdAt = '2000-01-01 00:00:00'") }
    await reject(expired, keepBoth: false)
    try await store.purgeExpiredTrash()
    let count = try await queue.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM cropBackup") }
    precondition(count == 0)
    print("PASS: seven-day crop recovery, Keep Both, live tabs, expiry, stale prompts and rollback")
}
