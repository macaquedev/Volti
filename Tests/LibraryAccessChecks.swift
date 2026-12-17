import Foundation
import GRDB

@MainActor
func checkLibraryAccess() async throws {
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: FileManager.default.temporaryDirectory)
    let original = try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO score(id,filename,title,addedAt,sha256,fileSize,modifiedAt)
            VALUES (1,'A.pdf','A',CURRENT_TIMESTAMP,'original',1,CURRENT_TIMESTAMP)
            """)
        return try Score.fetchOne(db)!
    }
    let access = LibraryAccess()
    let owner = AppModel(original, store: store), other = AppModel(original, store: store)
    let windows = WindowSessions<AppModel>()
    windows.update(owner, active: true)
    windows.update(other, active: false)
    func restore() throws { try access.beginRestore(removing: false, windows: windows.all) }
    func blocked() {
        do { try restore(); preconditionFailure("Restored over a draft or active import") }
        catch { precondition(!access.restoring) }
    }

    other.panel = .tool(.scan)
    blocked()
    if case .tool(.scan) = other.panel {} else { preconditionFailure() }
    other.panel = nil
    other.editingItems = true
    blocked()
    precondition(other.editingItems)
    other.editingItems = false
    other.busy = true
    blocked()
    other.busy = false

    // Reserve synchronously, then suspend after filename resolution.
    let (started, ready) = AsyncStream<Void>.makeStream()
    let (pause, release) = AsyncStream<Void>.makeStream()
    let work = access.startImport {
        let resolved = try? await queue.read { db in try Score.fetchOne(db) }
        precondition(resolved == original)
        ready.finish()
        for await _ in pause { break }
    }!
    blocked()
    for await _ in started {}
    blocked()
    work.cancel()
    release.finish()
    await work.value
    precondition(access.importsInProgress == 0)
    try restore()
    let rejected = access.startImport { preconditionFailure("Imported during restore") }
    precondition(rejected == nil && !access.beginImport())
    access.endRestore()
    let next = access.startImport {}!
    await next.value
    precondition(access.importsInProgress == 0)
    try await checkBackupIdentities(queue, original: original)
    print("PASS: restore excludes scan and setlist drafts, suspended imports and stale backup score IDs")
}

private func checkBackupIdentities(_ queue: DatabaseQueue, original: Score) async throws {
    let collections = CollectionsStore(dbQueue: queue)
    let entry = ForScoreSetlistEntry(title: "A", filename: "A.pdf")
    let list = ForScoreSetlist(name: "Suite", entries: [entry, .init(title: "Pause", filename: nil), entry])
    let snapshot = ["A.pdf": original]
    func reject(_ change: String) async throws {
        try await queue.write { db in try db.execute(sql: change) }
        do {
            _ = try await collections.importBackupSetlist(list, matching: snapshot)
            preconditionFailure("Stale backup linked another document")
        } catch CocoaError.fileReadUnknown {}
        let count = try await queue.read { db in try Setlist.fetchCount(db) }
        precondition(count == 0)
    }
    try await reject("UPDATE score SET sha256 = 'changed'")
    try await reject("UPDATE score SET sha256 = 'original', legacyPDFLength = 1")
    try await reject("UPDATE score SET legacyPDFLength = NULL, deletedAt = CURRENT_TIMESTAMP")
    try await reject("""
        UPDATE score SET deletedAt = NULL, filename = 'B.pdf';
        INSERT INTO score(id,filename,title,addedAt,sha256,fileSize,modifiedAt)
        VALUES (2,'A.pdf','A',CURRENT_TIMESTAMP,'original',1,CURRENT_TIMESTAMP)
        """)
    let fresh = try await queue.read { db in try Score.fetchOne(db, key: 2)! }
    let missing = try await collections.importBackupSetlist(list, matching: ["A.pdf": fresh])
    let links = try await queue.read { db in try SetlistItem.order(Column("position")).fetchAll(db) }
    precondition(missing == [] && links.map(\.scoreID) == [2, nil, 2] && links[1].placeholderTitle == "Pause")
    let duplicate = try await collections.importBackupSetlist(list, matching: snapshot)
    precondition(duplicate == nil)
}
