import Foundation
import GRDB

func checkShareStorage() async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: folder) }
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let fixture = try ShareFixture(store: store)
    try checkStagedDrawingPDF(in: folder, data: fixture.data)

    // Keep one evolving library so collisions, edits and rollbacks interact.
    let (local, saved) = try await fixture.importLocalScore()
    try await fixture.checkSetlistFormats(local: local, saved: saved)
    try await fixture.checkRejectedImports(local: local)
    try await fixture.checkVersionChoices(local: local)
    try await fixture.checkDuplicateOccurrences(local: local, saved: saved)
    try await fixture.checkPromptedMatches()
    try await fixture.checkFileDestinations()
    try await fixture.checkLongFilenames()
    try await fixture.checkNativeAnnotations()
    try await fixture.checkPageButtons()
    try await checkShareReplacement(store, embedded: fixture.embedded, single: fixture.single, local: local)
    try await fixture.checkLegacyVersion()
    try await checkSharedLibraryMembership(in: folder.appendingPathComponent("Libraries"))
    for path in CommandLine.arguments.dropFirst() {
        try await fixture.checkReference(URL(fileURLWithPath: path))
    }
    try await fixture.checkPauseFirstReference()
}

private func checkStagedDrawingPDF(in folder: URL, data: Data) throws {
    let files = FileManager.default
    let url = folder.appendingPathComponent("drawing.pdf")
    defer { try? files.removeItem(at: url) }
    let modified = Date(timeIntervalSince1970: 1_700_000_000)
    func write(_ bytes: Data) throws {
        try bytes.write(to: url)
        try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }
    try write(data)
    let scan = try ScannedFile(file: DiskFile(url: url))
    try scan.verifyStagedFile()
    // Change only the metadata. Preserve the inode, mtime and length even
    // for the following invalid edit, so only a digest can distinguish it.
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    let metadata = try DiskFile(url: url)
    precondition(metadata.identity == scan.file.identity && metadata.modified == scan.file.modified)
    try scan.verifyStagedFile()
    var edit = data
    edit[edit.startIndex] ^= 1
    try write(edit)
    let changed = try DiskFile(url: url)
    precondition(changed.size == scan.file.size && changed.modified == scan.file.modified)
    precondition(changed.identity == scan.file.identity && changed.change != scan.file.change)
    do { try scan.verifyStagedFile(); preconditionFailure("Changed PDF passed a metadata-only check") }
    catch CocoaError.fileReadUnknown {}
    try data.write(to: url, options: .atomic)
    try files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    do { try scan.verifyStagedFile(); preconditionFailure("Replaced file passed a metadata-only check") }
    catch CocoaError.fileReadUnknown {}
    print("PASS: staged drawing PDF tolerates metadata updates and rejects edits and replacements")
}

private func scoreEntry(_ id: Int64, _ name: String) -> SetlistExport.Entry {
    .init(scoreID: id, title: "Title " + name, filename: name + ".pdf", identifier: UUID())
}

private struct ShareFixture {
    let store: ScoreStore
    var queue: DatabaseQueue { store.dbQueue }
    var folder: URL { store.documentsURL }
    var annotations: AnnotationStore { AnnotationStore(dbQueue: queue) }
    let files = FileManager.default
    let sentinel = Data("Existing contents".utf8)
    let pause = SetlistExport.Entry(scoreID: nil, title: "Cue & Pause", filename: UUID().uuidString, identifier: UUID())
    let data = fixturePDF("Source", pages: 3)
    let metadata = ForScoreMetadata(composer: "Composer", tags: "Study", rating: 3, tempo: 90,
                                    musicalKey: "D♯ major", durationSeconds: 5025, pitchSetting: "330.0|1|C")
    let list: SetlistExport
    let single: ForScoreShare
    let embedded: ForScoreShare

    init(store: ScoreStore) throws {
        self.store = store
        list = SetlistExport(title: "Suite", entries: [scoreEntry(1, "A"), pause, scoreEntry(2, "B"), scoreEntry(1, "A")])
        single = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: "A.pdf", title: "Local"))
        embedded = try ForScoreShare.parse(list.data(for: .includeScores, filesByID: [1: .init(pdf: data, metadata: metadata), 2: .init(pdf: data)]))
    }

    func items(_ list: Setlist?) async throws -> [SetlistItem] {
        try await queue.read { db in
            try SetlistItem.filter(Column("setlistID") == list?.id).order(Column("position")).fetchAll(db)
        }
    }

    func reject(_ share: ForScoreShare, title: String?, collision: ShareCollision) async throws {
        let counts = { @Sendable (db: Database) throws in
            try [Score.fetchCount(db), Setlist.fetchCount(db), SetlistItem.fetchCount(db),
                 AnnotationLayer.fetchCount(db), AnnotationMark.fetchCount(db), AnnotationImageRecord.fetchCount(db), PageButton.fetchCount(db)]
        }
        let before = try await queue.read(counts)
        let names = try files.contentsOfDirectory(atPath: folder.path).sorted()
        let unexpected = try? await store.importShare(share, setlistTitle: title, collision: collision)
        let after = try await queue.read(counts)
        let current = try files.contentsOfDirectory(atPath: folder.path).sorted()
        precondition(unexpected == nil && before == after && names == current)
    }

    func importLocalScore() async throws -> (Score, AnnotationSnapshot) {
        let initialConflict = try await store.shareCollisions(embedded)
        precondition(initialConflict.isEmpty)
        let imported = try await store.importShare(single, collision: .fail)
        let listConflict = try await store.shareCollisions(embedded)
        let scoreConflict = try await store.shareCollisions(single)
        precondition(Set(listConflict.keys) == ["A.pdf"] && scoreConflict.isEmpty)
        let local = imported.scores[0]
        let stored = try await queue.read { try Score.fetchOne($0, key: local.id) }
        precondition(local.documentAddedAt == stored?.documentAddedAt)
        precondition(local.title == "Local" && local.filename == "A.pdf" && local.pageCount == 3 && imported.setlist == nil)
        let layer = AnnotationLayer(id: -1, scoreID: local.id!, page: 0, name: "Local", position: 0,
                                    isVisible: true, createdAt: Date())
        let mark = AnnotationMark(id: -1, layerID: -1, page: 0, kind: .text, content: "Keep me", x: 1, y: 2, size: 3, colour: "#000000")
        let saved = try annotations.commit(.init(scoreID: local.id!, sha256: local.sha256, addedAt: local.addedAt), replacing: AnnotationSnapshot(),
                                           with: AnnotationSnapshot(layers: [layer], marks: [mark]))
        return (local, saved.snapshot)
    }

    func checkSetlistFormats(local: Score, saved: AnnotationSnapshot) async throws {
        for mode in [SetlistExport.Format.editable, .mostCompatible] {
            let parsed = try ForScoreShare.parse(list.data(for: mode))
            let conflict = try await store.shareCollisions(parsed)
            precondition(conflict.isEmpty)
            let result = try await store.importShare(parsed, setlistTitle: parsed.title ?? "Suite", collision: .keepBoth)
            let rows = try await items(result.setlist)
            precondition(result.scores.map(\.id) == [local.id] && result.missing == ["B.pdf"])
            precondition(rows.map(\.scoreID) == [local.id, nil, nil, local.id] && rows.map(\.position) == [0, 1, 2, 3])
            precondition(rows.map(\.placeholderTitle) == [nil, "Cue & Pause", "Title B", nil])
        }
        let result = try await store.importShare(embedded, setlistTitle: "Suite", collision: .keepBoth)
        let rows = try await items(result.setlist)
        precondition(result.setlist?.title == "Suite 3" && result.missing.isEmpty)
        precondition(result.scores.map(\.filename) == ["A 2.pdf", "B.pdf"])
        let a = result.scores[0], b = result.scores[1]
        precondition(a.id != b.id && a.id != local.id && ForScoreMetadata(a) == metadata && b.composer == nil)
        precondition(b.pitchSetting == nil && local.pitchSetting == nil)
        precondition(rows.map(\.scoreID) == [a.id, nil, b.id, a.id] && rows[1].placeholderTitle == pause.title)
        for score in [a, b, local] {
            let bytes = try store.pdfSource(for: score).data()
            let snapshot = try annotations.loadCurrent(scoreID: score.id!)
            precondition(bytes == data && snapshot == (score.id == local.id ? saved : AnnotationSnapshot()))
        }
        print("PASS: 4sc/4ss metadata, separate same-PDF scores, missing titles, repeated rows, pauses, collisions and local edits")
    }

    func checkRejectedImports(local: Score) async throws {
        let editable = try ForScoreShare.parse(list.data(for: .editable))
        try await reject(editable, title: "Suite", collision: .fail)
        let url = store.fileURL(for: local)
        // A matched PDF can change without changing length. All three operations
        // must reject the new bytes before moving files or changing the library.
        let before = try await queue.read { try Score.fetchOne($0, key: local.id) }
        var changed = data
        changed[changed.startIndex] ^= 1
        try changed.write(to: url)
        do {
            try await store.moveToTrash(local)
            preconditionFailure("Trashed a changed PDF")
        } catch CocoaError.fileReadUnknown {}
        var renamed = local
        renamed.title = "Changed PDF"
        do {
            _ = try await store.save([renamed], originals: [local])
            preconditionFailure("Renamed a changed PDF")
        } catch CocoaError.fileReadUnknown {}
        try await reject(embedded, title: "Changed PDF", collision: .preferExisting)
        let after = try await queue.read { try Score.fetchOne($0, key: local.id) }
        let untouched = try Data(contentsOf: url)
        precondition(before != nil && after == before && untouched == changed)

        try Data("replaced".utf8).write(to: url)
        try await reject(editable, title: "Stale", collision: .keepBoth)
        try await reject(embedded, title: "Stale", collision: .preferExisting)
        try await reject(embedded, title: "Stale", collision: .preferIncluded)
        try await reject(embedded, title: "Stale", collision: .duplicateOccurrences)
        try files.removeItem(at: url)
        let absent = try await store.importShare(editable, setlistTitle: "Absent", collision: .keepBoth)
        precondition(absent.missing == ["A.pdf", "A.pdf"])
        let missingRows = try await items(absent.setlist)
        precondition(missingRows.map(\.placeholderTitle) == ["Title A", "Cue & Pause", nil, "Title A"])
        try data.write(to: url)
        try await reject(embedded, title: nil, collision: .keepBoth)
        try await reject(embedded, title: "Conflict", collision: .fail)
        let conflicting = SetlistExport(title: "Conflict", entries: [scoreEntry(1, "C"), scoreEntry(2, "C")])
        for invalid in [list, conflicting] {
            let archive = try invalid.data(for: .includeScores, filesByID: [1: .init(pdf: data), 2: .init(pdf: Data("%PDF-broken".utf8))])
            try await reject(ForScoreShare.parse(archive), title: invalid.title, collision: .keepBoth)
        }
        try await queue.write { db in
            try db.execute(sql: """
                CREATE TABLE interrupt(id INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
                CREATE TRIGGER stopImport AFTER INSERT ON setlist WHEN NEW.title = 'Abort'
                BEGIN INSERT INTO interrupt VALUES (-1); END;
                """)
        }
        try await reject(embedded, title: "Abort", collision: .keepBoth)
    }

    func checkVersionChoices(local: Score) async throws {
        // My Version uses the existing ID even when the payload and title differ.
        // Distinct scores remain in first-appearance order with the new one first.
        let different = fixturePDF("Included", pages: 2)
        let mixed = SetlistExport(title: "Mixed", entries: [scoreEntry(3, "C"), scoreEntry(1, "A"), pause, scoreEntry(1, "A")])
        let archive = try ForScoreShare.parse(mixed.data(for: .includeScores,
            filesByID: [1: .init(pdf: different, metadata: metadata), 3: .init(pdf: data)]))
        let detectsMatch = try await store.shareCollisions(archive)
        precondition(detectsMatch["A.pdf"]?.id == local.id)
        try await reject(archive, title: "Abort", collision: .preferExisting)
        let mine = try await store.importShare(archive, setlistTitle: "Mixed", collision: .preferExisting)
        let mixedRows = try await items(mine.setlist)
        precondition(mine.scores.map(\.filename) == ["C.pdf", "A.pdf"])
        precondition(mine.scores[1].id == local.id && mine.scores[1].title == local.title && mine.scores[1].tags == nil)
        precondition(mixedRows.map(\.scoreID) == [mine.scores[0].id, local.id, nil, local.id])
        let namesAfter = try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".pdf") }.sorted()
        let localBytes = try Data(contentsOf: store.fileURL(for: local))
        precondition(namesAfter == ["A 2.pdf", "A.pdf", "B.pdf", "C.pdf"] && localBytes == data)
        try await queue.write { db in
            try db.execute(sql: "UPDATE score SET composer = 'QA Composer' WHERE id = ?", arguments: [local.id])
        }
        let plain = SetlistExport(title: "Plain", entries: [scoreEntry(1, "A"), scoreEntry(1, "A")])
        let same = try ForScoreShare.parse(plain.data(for: .includeScores, filesByID: [1: .init(pdf: data)]))
        let reused = try await store.importShare(same, setlistTitle: "Plain", collision: .preferIncluded)
        let repeated = try await items(reused.setlist)
        precondition(reused.scores.map(\.id) == [local.id] && reused.scores[0].composer == "QA Composer")
        precondition(repeated.map(\.scoreID) == [local.id, local.id] && reused.scores[0].filename == "A.pdf")
        try await reject(archive, title: "Abort", collision: .preferIncluded)
        let included = try await store.importShare(archive, setlistTitle: "Included", collision: .preferIncluded)
        let version = included.scores[1]
        let newRows = try await items(included.setlist)
        let originalRows = try await items(mine.setlist)
        let includedData = try store.pdfSource(for: version).data()
        let preservedData = try store.pdfSource(for: local).data()
        precondition(included.scores[0].id == mine.scores[0].id)
        precondition(version.filename == "A 3.pdf" && version.id != local.id && ForScoreMetadata(version) == metadata)
        precondition(includedData == different && preservedData == data)
        precondition(newRows.map(\.scoreID) == [included.scores[0].id, version.id, nil, version.id])
        precondition(originalRows.map(\.scoreID) == mixedRows.map(\.scoreID))
    }

    func checkDuplicateOccurrences(local: Score, saved: AnnotationSnapshot) async throws {
        // Splitting occurrences must still reject metadata conflicts under the same filename.
        let conflict = SetlistExport(title: "Metadata conflict", entries: [scoreEntry(1, "A"), pause, scoreEntry(2, "A")])
        let archive = try conflict.data(for: .includeScores, filesByID: [1: .init(pdf: data, metadata: metadata), 2: .init(pdf: data)])
        let inconsistent = try ForScoreShare.parse(archive)
        precondition(inconsistent.entries[0].metadata != inconsistent.entries[2].metadata)
        try await reject(inconsistent, title: conflict.title, collision: .duplicateOccurrences)

        let repeatList = SetlistExport(title: "Duplicate", entries: [
            scoreEntry(1, "A"), pause, scoreEntry(4, "D"), scoreEntry(1, "A"), scoreEntry(4, "D")
        ])
        let duplicates = try ForScoreShare.parse(repeatList.data(for: .includeScores, filesByID: [1: .init(pdf: data), 4: .init(pdf: data)]))
        try await reject(duplicates, title: "Abort", collision: .duplicateOccurrences)
        let separate = try await store.importShare(duplicates, setlistTitle: "Duplicate", collision: .duplicateOccurrences)
        let copies = separate.scores
        let separateRows = try await items(separate.setlist)
        precondition(copies.map(\.filename) == ["A 4.pdf", "D.pdf", "A 5.pdf"])
        precondition(separateRows.map(\.scoreID) == [copies[0].id, nil, copies[1].id, copies[2].id, copies[1].id])
        precondition(copies[0].id != copies[2].id && copies.allSatisfy { $0.sha256 == local.sha256 })
        precondition(separateRows[1].placeholderTitle == pause.title && separate.missing.isEmpty)
        print("PASS: Setlist Version preserves identical local records, Duplicate Score separates matched occurrences")
        let after = try annotations.loadCurrent(scoreID: local.id!)
        precondition(after == saved)
        print("PASS: no partial scores, setlists or files on invalid PDF, conflicting records, collision or failed SQL commit")
    }

    func checkPromptedMatches() async throws {
        let original = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: "Song.pdf", title: "Local"))
        let local = try await store.importShare(original, collision: .fail).scores[0]
        let list = SetlistExport(title: "Numbered", entries: [scoreEntry(1, "Song"), scoreEntry(2, "Song 2")])
        let other = fixturePDF("Other", pages: 2)
        let share = try ForScoreShare.parse(list.data(for: .includeScores, filesByID: [1: .init(pdf: data), 2: .init(pdf: other)]))
        let prompted = try await store.shareCollisions(share)
        precondition(prompted.count == 1 && prompted["Song.pdf"]?.id == local.id)
        try await store.moveToTrash(local)
        let replacement = try await store.importShare(original, collision: .fail).scores[0]
        precondition(replacement.id != local.id)
        for choice in [ShareCollision.preferExisting, .preferIncluded, .duplicateOccurrences] {
            let stale = try? await store.importShare(share, setlistTitle: "Stale version", collision: choice,
                                                     promptedMatches: prompted)
            precondition(stale == nil)
        }
        let untouched = try await store.existingShareList(named: "Stale version")
        let current = try await store.shareCollisions(share)
        precondition(untouched == nil && current.count == 1 && current["Song.pdf"]?.id == replacement.id)
        let imported = try await store.importShare(share, setlistTitle: list.title, collision: .duplicateOccurrences,
                                                    promptedMatches: current)
        precondition(imported.scores.map(\.filename) == ["Song 2.pdf", "Song 2 2.pdf"])
        let rows = try await items(imported.setlist)
        precondition(rows.map(\.scoreID) == imported.scores.map(\.id))
        let bytes = try (imported.scores + [replacement]).map { try store.pdfSource(for: $0).data() }
        precondition(bytes == [data, other, data])
        print("PASS: stale choice rejected after same-name replacement and numbered imports stay distinct")
    }

    func checkFileDestinations() async throws {
        // Keep archive paths inert, including URL escapes, and never write into a
        // symbolic link. A dangling link still occupies a filename on disk.
        let untouched = folder.appendingPathComponent("Existing.pdf")
        let absentTarget = folder.appendingPathComponent("Absent.pdf")
        let liveLink = folder.appendingPathComponent("Occupied.pdf")
        let deadLink = folder.appendingPathComponent("Occupied 2.pdf")
        try sentinel.write(to: untouched)
        try files.createSymbolicLink(at: liveLink, withDestinationURL: untouched)
        try files.createSymbolicLink(at: deadLink, withDestinationURL: absentTarget)
        let occupied = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: "Occupied.pdf", title: "Shared"))
        try await reject(occupied, title: nil, collision: .fail)
        async let first = store.importShare(occupied, collision: .keepBoth)
        async let second = store.importShare(occupied, collision: .keepBoth)
        let added = try await (first.scores + second.scores)
        precondition(Set(added.map(\.filename)) == ["Occupied 3.pdf", "Occupied 4.pdf"])
        let bytes = try Data(contentsOf: untouched)
        let live = try files.destinationOfSymbolicLink(atPath: liveLink.path)
        let dead = try files.destinationOfSymbolicLink(atPath: deadLink.path)
        precondition(bytes == sentinel && !files.fileExists(atPath: absentTarget.path))
        precondition(live == untouched.path && dead == absentTarget.path)
        let literal = "dir%2FTitle.pdf"
        let escaped = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: literal, title: "../ignored"))
        let copy = try await store.importShare(escaped, collision: .fail)
        let placed = store.fileURL(for: copy.scores[0])
        precondition(placed.lastPathComponent == literal && placed.deletingLastPathComponent().path == folder.path)
        print("PASS: literal escapes, live and dangling links, simultaneous non-overwriting copies")
    }

    func checkLongFilenames() async throws {
        // A full-length basename is valid until a collision needs another suffix.
        let longStem = String(repeating: "x", count: 251)
        let longName = longStem + ".pdf"
        let full = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: longName, title: "Long"))
        let longOriginal = try await store.importShare(full, collision: .fail)
        let longCopy = try await store.importShare(full, collision: .keepBoth)
        precondition(longCopy.scores[0].filename == String(longStem.prefix(249)) + " 2.pdf")
        try await store.duplicate(longOriginal.scores)
        let copyURL = folder.appendingPathComponent(String(longStem.prefix(249)) + " 3.pdf")
        let duplicateBytes = try Data(contentsOf: copyURL)
        let originalBytes = try store.pdfSource(for: longOriginal.scores[0]).data()
        precondition(duplicateBytes == data && originalBytes == data)

        let generatedURL = GeneratedPDF.temporaryURL(named: longStem)
        defer { try? files.removeItem(at: generatedURL.deletingLastPathComponent()) }
        try sentinel.write(to: generatedURL)
        let names = store.copyIntoDocuments([generatedURL, generatedURL])
        precondition(names == [" 4.pdf", " 5.pdf"].map { String(longStem.prefix(249)) + $0 })
        for name in names {
            let copied = try Data(contentsOf: folder.appendingPathComponent(name))
            precondition(copied == sentinel)
        }

        let cluster = "👩🏽"
        let head = String(repeating: "a", count: 251 - cluster.utf8.count)
        let name = head + cluster + ".PDF"
        let generated = GeneratedPDF.filename(named: head + cluster + "next")
        precondition(generated == head + cluster + ".pdf")
        let escapedCase = try ForScoreShare.parse(ForScoreFile(pdf: data).data(filename: name, title: "Long case"))
        let originalURL = folder.appendingPathComponent(name.lowercased())
        try sentinel.write(to: originalURL)
        try await reject(escapedCase, title: nil, collision: .fail)
        let collision = try await store.importShare(escapedCase, collision: .keepBoth)
        precondition(collision.scores[0].filename == head + " 2.PDF")
        let preserved = try Data(contentsOf: originalURL)
        precondition(preserved == sentinel)
        let numbered = Set([longName] + (2...9).map { String(longStem.prefix(249)).uppercased() + " \($0).PDF" })
        let next = store.uniqueDestination(for: longName, reserving: numbered)
        precondition(next.lastPathComponent == String(longStem.prefix(248)) + " 10.pdf")
        let huge = "a" + String(repeating: "\u{301}", count: 125) + ".pdf"
        let hugeCopy = store.uniqueDestination(for: huge, reserving: [huge, "score 2.pdf"])
        precondition(hugeCopy.lastPathComponent == "Score 3.pdf")
        print("PASS: byte-limited duplicate names, preserved extension, full Unicode characters, folded disk and reserved names")
    }

    func checkPageButtons() async throws {
        let reader = ReaderStorage(dbQueue: queue)
        func archive(_ buttons: [ForScoreButton]) throws -> ForScoreShare {
            try ForScoreShare.parse(ForScoreFile(pdf: data, metadata: metadata, buttons: buttons).data(filename: "Buttons.pdf", title: "Buttons"))
        }
        let invalid = ForScoreButton(page: 3, x: 0.5, y: 0.25, label: "", isRing: false, action: .note("Off page"))
        try await reject(archive([invalid]), title: nil, collision: .fail)
        let outside = ForScoreButton(page: 0, x: 0.7, y: 0.5, label: "", isRing: false, action: .goTo(page: 3))
        try await reject(archive([outside]), title: nil, collision: .fail)
        let initial = try await store.importShare(archive([]), collision: .fail)
        let id = initial.scores[0].id!
        let score = try await queue.read { db in try Score.fetchOne(db, key: id)! }
        let note = PageButton(scoreID: id, page: 1, x: 0.25, y: 0.75, action: .note,
                              value: "Agitato", label: "Cue", isRing: true)
        _ = try reader.commit(.addButton(note), scoreID: id, sha256: score.sha256, addedAt: score.addedAt)
        var delay = MIDICommand(kind: .delay)
        delay.milliseconds = 42
        var program = MIDICommand(kind: .program)
        program.channel = 3
        program.msb = 11
        program.lsb = 25
        program.program = 57
        var control = MIDICommand(kind: .control)
        control.channel = 2
        control.control = 7
        control.value = 83
        var song = MIDICommand(kind: .song)
        song.song = 19
        var hex = MIDICommand(kind: .hex)
        hex.hex = "C0 2A"
        var noChannel = MIDICommand(kind: .program)
        noChannel.program = 51
        var noBank = MIDICommand(kind: .program)
        noBank.channel = 2
        noBank.program = 23
        var noProgram = MIDICommand(kind: .program)
        noProgram.channel = 2
        noProgram.msb = 11
        var ccOnly = MIDICommand(kind: .control)
        ccOnly.control = 7
        var zero = MIDICommand(kind: .song)
        zero.song = 0
        let commands = [program, control, delay, song, hex, noChannel, noBank, MIDICommand(kind: .program), noProgram,
                        MIDICommand(kind: .control), ccOnly, MIDICommand(kind: .song), MIDICommand(kind: .song),
                        MIDICommand(kind: .delay), MIDICommand(kind: .hex), zero]
        let midi = PageButton(scoreID: id, page: 1, x: 0.5, y: 0.75, action: .midi,
                              value: MIDIButtonValue(commands: commands).encoded, label: "", isRing: false)
        let saved = try reader.commit(.addButton(midi), scoreID: id, sha256: score.sha256, addedAt: score.addedAt)
        let buttons = try await store.archiveButtons(for: score)
        var stale = score
        stale.sha256 += "stale"
        let invalidRead = try? await store.archiveButtons(for: stale)
        precondition(invalidRead == nil)
        let restored = try await store.importShare(archive(buttons), collision: .keepBoth)
        let copy = restored.scores[0]
        let recovered = try await reader.loadPages(scoreID: copy.id!)
        let original = try await reader.loadPages(scoreID: id)
        let expected = try await store.archiveButtons(for: copy)
        precondition(buttons.count == 2 && buttons == expected && original.buttons == saved.buttons)
        let copied = MIDIButtonValue.read(recovered.buttons[1].value)!.commands
        precondition(copied.map(\.kind) == commands.map(\.kind))
        precondition(copied[0].channel == 3 && copied[0].program == 57 && copied[0].msb == 11 && copied[0].lsb == 25)
        precondition(copied[1].channel == 2 && copied[1].control == 7 && copied[1].value == 83)
        precondition(copied[2].milliseconds == 42 && copied[3].song == 19 && copied[4].hex == "C0 2A")
        precondition(copied[5].channel == nil && copied[5].program == 51 && copied[5].packets.isEmpty)
        precondition(copied[6].msb == nil && copied[6].lsb == nil && copied[6].packets == [[0xC1, 23]])
        precondition(copied[7].channel == nil && copied[7].program == nil && copied[7].packets.isEmpty)
        precondition(copied[8].program == nil && copied[8].msb == 11 && copied[8].packets.isEmpty)
        precondition(copied[9...14].allSatisfy { $0.packets.isEmpty })
        precondition(copied[9].control == nil && copied[10].control == 7 && copied[10].value == nil)
        precondition(copied[11].song == nil && copied[12].song == nil && copied[13].milliseconds == nil)
        precondition(copied[14].hex == "" && copied[15].song == 0 && copied[15].packets == [[0xF3, 0]])
        precondition(Set(copied.map(\.id)).isDisjoint(with: commands.map(\.id)))
        precondition(recovered.buttons[0].id != original.buttons[0].id && recovered.buttons[0].scoreID == copy.id)
        let source = try store.pdfSource(for: copy).data()
        precondition(source == data && copy.midi == ScoreMIDI() && ForScoreMetadata(copy) == metadata)
        // Same PDF, no metadata. Buttons still distinguish the included version
        // and must roll back with the score if the setlist cannot be committed.
        let list = SetlistExport(title: "Notes", entries: [scoreEntry(1, "Buttons"), scoreEntry(1, "Buttons")])
        let share = try ForScoreShare.parse(list.data(for: .includeScores, filesByID: [1: .init(pdf: data, buttons: buttons)]))
        try await reject(share, title: "Abort", collision: .preferIncluded)
        let included = try await store.importShare(share, setlistTitle: "Cues", collision: .preferIncluded)
        let again = try await store.archiveButtons(for: included.scores[0])
        precondition(included.scores.count == 1 && included.scores[0].id != id && again == buttons)
        let duplicates = try await store.importShare(share, setlistTitle: "Repeated MIDI", collision: .duplicateOccurrences)
        precondition(duplicates.scores.count == 2)
        var ids = Set(copied.map(\.id))
        for score in duplicates.scores {
            let pages = try await reader.loadPages(scoreID: score.id!)
            let sequence = MIDIButtonValue.read(pages.buttons[1].value)!.commands
            precondition(sequence.map(\.kind) == commands.map(\.kind))
            precondition(ids.isDisjoint(with: sequence.map(\.id)))
            ids.formUnion(sequence.map(\.id))
        }
        let jump = ForScoreButton(page: 0, x: 0.3, y: 0.5, label: "Next", isRing: false, action: .goTo(page: 1))
        let actions: [ForScoreButton.Action] = [
            .tempo(""), .tempo("111"), .metronome(tempo: 0, delay: 0), .metronome(tempo: 123, delay: 25),
            .pitch(note: 0, style: .standard, octave: .middle), .pitch(note: 12, style: .clarinet, octave: .lower),
            .pitch(note: 3, style: .clarinet, octave: .middle), .pitch(note: 2, style: .piano, octave: .higher),
            .pitch(note: 2, style: .tone, octave: .higher), .metronome(tempo: 300, delay: 135),
            .playAudio(time: 0, delay: 0), .seekAudio(time: 0),
            .playAudio(time: 15, delay: 2), .seekAudio(time: 15), .openLink("https://example.invalid")
        ]
        let controls = actions.enumerated().map { i, action in
            ForScoreButton(page: 1, x: Double(i) / Double(actions.count), y: 0.3, label: "", isRing: true, action: action)
        }
        let other = try await store.importShare(archive([jump] + controls), collision: .keepBoth)
        let otherID = other.scores[0].id!
        let local = try await reader.loadPages(scoreID: otherID)
        let destination = ButtonDestination(encoded: local.buttons[0].value)
        precondition(destination == ButtonDestination(scoreID: otherID, offset: 1) && otherID != id)
        let rebuilt = try await store.archiveButtons(for: other.scores[0])
        precondition(rebuilt == [jump] + controls)
        var go = local.buttons[0]
        go.page = 1
        let slice = try PDFExportPages(score: score, pages: 1..<3)
        for raw in ["3", ButtonDestination(scoreID: otherID, offset: 2).encoded] {
            go.value = raw
            let mapped = try ForScoreButton.export(go, pages: slice)
            precondition(mapped.page == 0 && mapped.action == .goTo(page: 1))
        }
        for raw in ["", "1", "4", ButtonDestination(scoreID: id, offset: 1).encoded,
                    ButtonDestination(scoreID: otherID, bookmarkID: 4, offset: 1).encoded] {
            go.value = raw
            let invalid = try? ForScoreButton.export(go, pages: slice)
            precondition(invalid == nil)
        }
        let pitches = local.buttons.filter { $0.action == .pitch }.compactMap { PitchButtonValue.read($0.value) }
        precondition(pitches == [PitchButtonValue(pitchClass: nil, octaveShift: 0, style: .default),
                                 PitchButtonValue(pitchClass: 11, octaveShift: -1, style: .clarinet),
                                 PitchButtonValue(pitchClass: 2, octaveShift: 0, style: .clarinet),
                                 PitchButtonValue(pitchClass: 1, octaveShift: 1, style: .piano),
                                 PitchButtonValue(pitchClass: 1, octaveShift: 1, style: .tone)])
        print("PASS: independent page buttons, stale score, metadata, invalid pages, included files and rollback")
    }

    func checkNativeAnnotations() async throws {
        // One transparent-canvas image and one independently editable text
        // record. The repeated file is stored exactly once.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==")!
        let text: [String: Any] = [
            "origin.x": 0.25, "origin.y": 0.5, "size.x": 160, "size.y": 34.5,
            "text": "Dolce", "fontColor": "Blue", "fontSize": 16, "fontFace": "Helvetica",
            "fontWeight": 0, "layerVisible": 1, "layerID": UUID().uuidString
        ]
        func nativeList(page: Int = 2, conflict: Bool = false) throws -> ForScoreShare {
            let title = "Overlay", name = "Overlay.pdf"
            var record = try ForScoreFile(pdf: data).fields(filename: name, title: title)
            record["\(name)|\(page).png"] = png
            record["\(name)|\(page)|textAnnotations"] = [text]
            var repeatFile = record
            if conflict { repeatFile.removeValue(forKey: "\(name)|\(page).png") }
            let rows = (0..<2).map { _ in ["Title": title, "FilePath": name, "Identifier": UUID().uuidString] }
            let archiver = NSKeyedArchiver(requiringSecureCoding: true)
            archiver.encode(rows as NSArray, forKey: "setlist")
            archiver.encode([record, repeatFile] as NSArray, forKey: "files")
            archiver.finishEncoding()
            return try ForScoreShare.parse(Gzip.compress(archiver.encodedData))
        }
        try await reject(nativeList(page: 4), title: "Out of bounds", collision: .keepBoth)
        try await reject(nativeList(conflict: true), title: "Conflict", collision: .keepBoth)
        let nativeShare = try nativeList()
        try await reject(nativeShare, title: "Abort", collision: .keepBoth)
        let native = try await store.importShare(nativeShare, setlistTitle: "Native", collision: .fail)
        let target = native.scores[0]
        let occurrences = try await items(native.setlist)
        precondition(native.scores.count == 1 && occurrences.map(\.scoreID) == [target.id, target.id])
        let original = try annotations.loadCurrent(scoreID: target.id!)
        precondition(original.layers.count == 1 && original.layers[0].page == 1 && original.drawings.isEmpty)
        precondition(original.images == [DrawingKey(layerID: original.layers[0].id!, page: 1): png])
        precondition(original.marks.count == 1 && original.marks[0].kind == .text && original.marks[0].content == "Dolce")
        precondition(original.marks[0].page == 1 && original.marks[0].layerID == original.layers[0].id)
        var edit = original
        edit.marks[0].content = "Forte"
        edit.layers[0].isVisible = false
        _ = try annotations.commit(.init(scoreID: target.id!, sha256: target.sha256, addedAt: target.addedAt), replacing: original, with: edit)
        let edited = try annotations.loadCurrent(scoreID: target.id!)
        let nativeBytes = try store.pdfSource(for: target).data()
        precondition(edited.images == original.images && edited.marks[0].content == "Forte" && !edited.layers[0].isVisible)
        precondition(nativeBytes == data)
        try await checkLocalEdits(target, share: nativeShare, edited: edited)
        print("PASS: native share image and editable text, repeated file, original bytes, invalid page, conflicting layers and rollback")
    }

    func checkLocalEdits(_ target: Score, share nativeShare: ForScoreShare, edited: AnnotationSnapshot) async throws {
        let linked = try await store.importShare(nativeShare, setlistTitle: "Existing", collision: .preferExisting)
        let originalAfter = try annotations.loadCurrent(scoreID: target.id!)
        precondition(linked.scores.map(\.id) == [target.id] && originalAfter == edited)
        let nativeURL = store.fileURL(for: target)
        try files.removeItem(at: nativeURL)
        let missingConflict = try await store.shareCollisions(nativeShare)
        precondition(missingConflict.isEmpty)
        try data.write(to: nativeURL)
        try await store.moveToTrash(target)
        let trashedConflict = try await store.shareCollisions(nativeShare)
        precondition(trashedConflict.isEmpty)
        let trashed = try await queue.read { db in try Score.fetchOne(db, key: target.id!)! }
        try await store.restoreFromTrash(trashed)
        print("PASS: My Version reuses verified local edits while absent files and Trash are excluded")
    }

    func checkPauseFirstReference() async throws {
        let list = SetlistExport(title: "Pause first", entries: [
            pause, scoreEntry(1, "First"), scoreEntry(2, "Second"), scoreEntry(1, "First")
        ])
        let archive = try list.data(for: .includeScores, filesByID: [
            1: .init(pdf: data), 2: .init(pdf: fixturePDF("Other", pages: 2), metadata: metadata)
        ])
        let file = folder.appendingPathComponent("PauseFirst.4ss")
        try archive.write(to: file, options: .withoutOverwriting)
        defer { try? files.removeItem(at: file) }
        try await checkReference(file)
    }

    func checkReference(_ file: URL) async throws {
        let share = try ForScoreShare.parse(Data(contentsOf: file))
        let loaded = try await store.importShare(share, setlistTitle: "Reference", collision: .keepBoth)
        if share.format == .score {
            precondition(loaded.setlist == nil && loaded.scores.count == 1)
            try checkReferencePDF(share.entries[0], score: loaded.scores[0],
                                  native: file.lastPathComponent.hasSuffix("Native.4sc"))
        } else {
            try await checkReferenceSetlist(share, loaded: loaded)
        }
        print("PASS: reference import", file.lastPathComponent)
    }

    private func checkReferenceSetlist(_ share: ForScoreShare, loaded: ShareImportResult) async throws {
        guard let list = loaded.setlist else { preconditionFailure("Missing reference setlist") }
        let rows = try await items(list)
        precondition(rows.count == share.entries.count)
        // keepBoth can rename files. Scores follow first appearance, while rows retain every occurrence.
        var ids: [String: Int64] = [:]
        for (row, source) in zip(rows, share.entries) {
            guard let name = source.filename else {
                precondition(row.scoreID == nil && row.placeholderTitle == source.title)
                continue
            }
            guard share.format == .includeScores else { continue }
            if ids[name] == nil {
                precondition(ids.count < loaded.scores.count, "Missing embedded score")
                let score = loaded.scores[ids.count]
                try checkReferencePDF(source, score: score)
                guard let id = score.id else { preconditionFailure("Missing score ID") }
                ids[name] = id
            }
            precondition(row.scoreID == ids[name])
        }
        if share.format == .includeScores {
            precondition(loaded.missing.isEmpty && ids.count == loaded.scores.count && Set(ids.values).count == ids.count)
        }
    }

    private func checkReferencePDF(_ source: ForScoreShare.Entry, score: Score, native: Bool = false) throws {
        let bytes = try store.pdfSource(for: score).data()
        let pdf = try PDFFile(bytes: Array(bytes))
        let pages = try pdf.pages()
        precondition(bytes == source.pdfData && score.pageCount == pages.count)
        if let extras = source.metadata { precondition(ForScoreMetadata(score) == extras) }
        if native {
            let snapshot = try annotations.loadCurrent(scoreID: score.id!)
            precondition(snapshot.layers.count == 1 && snapshot.layers[0].page == 0 && snapshot.drawings.isEmpty)
            precondition(snapshot.images.count == 1 && snapshot.images.values.first == source.annotations.images[1])
            precondition(snapshot.marks.count == 1 && snapshot.marks[0].content == "Allegro marcato")
            precondition(snapshot.marks[0].kind == .text && snapshot.marks[0].layerID == snapshot.layers[0].id)
        }
        if let count = pdf.catalog["VoltiAnnotations"]?.integer {
            let marks = pages.reduce(0) { $0 + (pdf.resolve($1.dictionary["Annots"]).array?.count ?? 0) }
            precondition(marks >= count)
        }
    }
}

private func checkSharedLibraryMembership(in folder: URL) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let queue = try AppDatabase.makeInMemory()
    let store = ScoreStore(dbQueue: queue, documentsURL: folder)
    let collections = CollectionsStore(dbQueue: queue)
    let fixture = try ShareFixture(store: store)
    let source = try await store.createLibrary(title: "Source")
    let target = try await store.createLibrary(title: "Target")
    try await store.selectLibrary(source)
    let (local, _) = try await fixture.importLocalScore()
    let id = local.id!
    let document = AnnotationDocument(scoreID: id, sha256: local.sha256, addedAt: local.addedAt)
    try await collections.saveBookmark(nil, for: document, title: "Page", startPage: 0, endPage: nil)
    try await collections.saveBookmark(nil, for: document, title: "Item", startPage: 1, endPage: 2)
    let original = try await queue.read { db in try Set(Score.fetchAll(db)) }
    precondition(original.count == 3)

    try await store.selectLibrary(target)
    // An Item filed by itself still exports from its physical parent.
    let child = original.first { $0.isItemBookmark }!
    try await queue.write { db in
        try db.execute(sql: "INSERT INTO library_score(libraryID, itemID) VALUES (?, ?)", arguments: [target.id, child.id])
        let scope = try LibrarySnapshot.load(db)
        precondition(scope.scores[target.id] == [child.id!])
        try PDFExportItem.validateDocuments([.score(child), .placeholder("Pause"), .score(child)], in: db)
        try db.execute(sql: "DELETE FROM library_score WHERE libraryID = ? AND itemID = ?", arguments: [target.id, child.id])
    }
    let matches = try await store.shareCollisions(fixture.embedded)
    precondition(matches.count == 1 && matches["A.pdf"]?.id == id)
    let result = try await store.importShare(fixture.embedded, setlistTitle: "Mixed", collision: .preferExisting,
                                             promptedMatches: matches)
    let rows = try await fixture.items(result.setlist)
    precondition(result.missing.isEmpty && result.scores.count == 2)
    let added = result.scores[1].id!
    precondition(rows.map(\.scoreID) == [id, nil, added, id] && added != id)
    let state = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(state.libraryID(forSetlist: result.setlist?.id) == target.id)
    precondition(state.placeholderCounts[target.id] == 1)
    precondition(state.scores[source.id] == Set(original.compactMap(\.id)))
    precondition(state.scores[target.id] == [id, added])

    // A list-only overwrite from All Libraries must use the retained list owner.
    try await store.setMembership(in: target, scores: [local], included: false)
    try await store.selectLibrary(nil)
    let snapshot = try await store.existingShareList(named: "Mixed")!
    let references = try ForScoreShare.parse(fixture.list.data(for: .mostCompatible))
    let unfiled = try await store.importShare(references, setlistTitle: "Unfiled", collision: .keepBoth)
    let before = try await queue.read { try LibrarySnapshot.load($0) }
    precondition(before.libraryID(forSetlist: unfiled.setlist?.id) == nil)
    precondition(before.scores[target.id] == [added] && before.scores[source.id] == state.scores[source.id])
    let linked = try await store.importShare(references, setlistTitle: "Mixed", collision: .keepBoth, replacing: snapshot)
    let after = try await queue.read { try LibrarySnapshot.load($0) }
    let scores = try await queue.read { db in try Set(Score.fetchAll(db)) }
    precondition(linked.setlist == snapshot.list && linked.setlist?.id == result.setlist?.id && linked.missing.isEmpty)
    precondition(after.scores == state.scores && after.placeholderCounts == state.placeholderCounts)
    precondition(original.isSubset(of: scores) && scores.count == 4)
    print("PASS: imported setlists file reused parents with their owner and preserve Page and Item identities")
}

private func checkShareReplacement(_ store: ScoreStore, embedded: ForScoreShare,
                                   single: ForScoreShare, local: Score) async throws {
    let title = "Overture", queue = store.dbQueue
    let collections = CollectionsStore(dbQueue: queue)
    let folder = try await collections.createSetlist(title: title, isFolder: true)
    let folderOnly = try await store.existingShareList(named: title)
    precondition(folderOnly == nil)
    let target = try await collections.createSetlist(title: title, parentID: folder.id, scoreIDs: [local.id!])
    let other = try await collections.createSetlist(title: "Other", parentID: folder.id, scoreIDs: [local.id!])
    let untouched = try await store.existingShareList(named: other.title)
    let initial = try await store.existingShareList(named: "  Overture  ")!
    precondition(initial.list.id == target.id && initial.items.count == 1)

    func reject(_ snapshot: ShareListSnapshot, _ archive: ForScoreShare, named name: String) async throws {
        let state = { @Sendable (db: Database) throws in
            try (Set(Setlist.fetchAll(db)), Set(SetlistItem.fetchAll(db)), Set(Score.fetchAll(db)), LibrarySnapshot.load(db))
        }
        let before = try await queue.read(state)
        let files = try FileManager.default.contentsOfDirectory(atPath: store.documentsURL.path).sorted()
        let result = try? await store.importShare(archive, setlistTitle: name, collision: .keepBoth, replacing: snapshot)
        let after = try await queue.read(state)
        let current = try FileManager.default.contentsOfDirectory(atPath: store.documentsURL.path).sorted()
        precondition(result == nil && before == after && files == current)
    }
    try await reject(initial, single, named: title)
    try await reject(initial, embedded, named: other.title)
    let ambiguous = try await collections.createSetlist(title: title)
    let unsafe = try await store.existingShareList(named: title)
    precondition(unsafe == nil)
    try await reject(initial, embedded, named: title)
    try await collections.deleteSetlists([ambiguous], activeID: nil)
    try await collections.appendPlaceholder("New cue", to: target.id!)
    try await reject(initial, embedded, named: title)
    // Another window can refile a list or switch libraries without changing
    // the list row or any occurrence. Neither authorizes the old overwrite.
    let unfiled = try await store.existingShareList(named: title)!
    let destination = try await store.createLibrary(title: "Refiled")
    let beforeMove = try await queue.read { try LibrarySnapshot.load($0) }
    try await collections.editSetlists([target], title: nil, parentID: folder.id,
        libraryChange: SetlistLibraryChange(original: beforeMove, libraryID: destination.id))
    try await reject(unfiled, embedded, named: title)
    let filed = try await store.existingShareList(named: title)!
    try await store.selectLibrary(destination)
    try await reject(filed, embedded, named: title)
    try await store.selectLibrary(nil)
    let current = try await store.existingShareList(named: title)!

    // Fail after new files, rows and the setlist replacement have been written.
    try await queue.write { db in
        try db.execute(sql: """
            CREATE TABLE rejectList(id INTEGER REFERENCES score(id) DEFERRABLE INITIALLY DEFERRED);
            CREATE TRIGGER stopReplacement AFTER DELETE ON setlistItem
            BEGIN INSERT INTO rejectList VALUES (-1); END;
            """)
    }
    try await reject(current, embedded, named: title)
    try await queue.write { db in try db.execute(sql: "DROP TRIGGER stopReplacement") }
    let imported = try await store.importShare(embedded, setlistTitle: title, collision: .preferExisting, replacing: current)
    let replaced = try await store.existingShareList(named: title)!
    let sibling = try await store.existingShareList(named: other.title)
    precondition(imported.setlist == current.list && replaced.list == current.list && sibling == untouched)
    precondition(replaced.items.map(\.scoreID) == [local.id, nil, imported.scores[1].id, local.id])
    precondition(replaced.items[1].placeholderTitle == "Cue & Pause")
    try await reject(current, embedded, named: title)
    let duplicate = try await store.importShare(embedded, setlistTitle: title, collision: .preferExisting)
    precondition(duplicate.setlist?.title == "Overture 2" && duplicate.setlist?.id != current.list.id)
    try await collections.deleteSetlists([target], activeID: nil)
    try await collections.createSetlist(title: title, parentID: folder.id)
    try await reject(replaced, embedded, named: title)
    print("PASS: setlist overwrite retains folder and ID, rejects stale entries and namesakes, rolls back files and rows")
}

// Platform boundary for the host harness. Production uses PDFKit and ImageIO.
// Keep the PNG intact so that the checks can verify the imported bytes exactly.
struct ForScoreImportDocument {
    private let pages: [PDFPageEntry]

    init(data: Data) throws { pages = try PDFFile(bytes: Array(data)).pages() }

    func pageSize(_ index: Int) throws -> CGSize {
        guard pages.indices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        return pages[index].geometry.displayedSize
    }

    static func cropToPage(_ png: Data, canvas: ForScoreCanvas) throws -> Data? { png }
}

private extension ShareFixture {
    func checkLegacyVersion() async throws {
        // Same bytes on disk, different visible revision. The local reader
        // omits the appended change; the archive has no such boundary.
        let pdf = try PDFFile(bytes: Array(data))
        let page = try pdf.pages()[0]
        var changed = page.dictionary
        changed["Annots"] = .array([])
        var update = PDFUpdate(file: pdf)
        update.replace(page.reference, with: .dictionary(changed))
        let full = data + update.serialized(file: pdf, baseLength: data.count, trailer: PDFDictionary())
        let archive = SetlistExport(title: "Revision", entries: [scoreEntry(1, "Legacy")])
        let share = try ForScoreShare.parse(archive.data(for: .includeScores, filesByID: [1: .init(pdf: full)]))
        let first = try await store.importShare(share, setlistTitle: "Base", collision: .keepBoth)
        let local = first.scores[0]
        try await queue.write { db in
            try db.execute(sql: "UPDATE score SET legacyPDFLength = ? WHERE id = ?", arguments: [data.count, local.id])
        }
        let existing = try await store.importShare(share, setlistTitle: "Mine", collision: .preferExisting)
        let incoming = try await store.importShare(share, setlistTitle: "Full", collision: .preferIncluded)
        let mine = existing.scores[0], included = incoming.scores[0]
        try checkPublishedStamp(included, in: store)
        let base = try store.pdfSource(for: mine).data()
        let published = try store.pdfSource(for: included).data()
        let untouched = try Data(contentsOf: store.fileURL(for: mine))
        precondition(mine.id == local.id && base == data && untouched == full)
        precondition(included.id != mine.id && published == full, "Setlist Version reused the local legacy prefix")
        try await queue.read { db in
            // Editing only the displayed title does not change the physical revision.
            var renamed = mine
            renamed.title += " (copy)"
            try PDFExportItem.validateDocuments([.score(renamed), .score(included)], in: db)
            do {
                try PDFExportItem.validateDocuments([.score(mine), .score(local)], in: db)
                preconditionFailure("A repeated score used a stale legacy boundary")
            } catch CocoaError.fileReadUnknown {}
        }
        try PDFExportItem.validateLegacyArchive(base, for: mine)
        // A whole original need not be readable by the incremental writer.
        try PDFExportItem.validateLegacyArchive(Data([0]), for: included)
        for bytes in [Data(full.prefix(1)), fixturePDF("Short", pages: 1)] {
            do {
                try PDFExportItem.validateLegacyArchive(bytes, for: mine)
                preconditionFailure("Accepted a truncated or wrong-page-count legacy PDF")
            } catch is PDFError {}
        }
        let rows = try await items(incoming.setlist)
        precondition(rows.map(\.scoreID) == [included.id])
        print("PASS: shared revision retains the full embedded PDF and independent local legacy prefix")
    }
}
