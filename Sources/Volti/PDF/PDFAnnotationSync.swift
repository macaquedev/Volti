import Compression
import CryptoKit
import Foundation
import GRDB
@preconcurrency import PDFKit
import PencilKit

/// Keeps each score's PDF in Documents carrying its annotations, layers and metadata as standard
/// PDF objects, appended as one incremental update after the original bytes, and reads back
/// deletions and layer visibility changes that other apps make to them.
actor PDFAnnotationSync {
    struct Report: Sendable {
        var path: String
        var annotationCount: Int
        var bytesBefore: Int
        var bytesAfter: Int
    }

    private struct FileChangedDuringWrite: Error {}

    nonisolated let dbQueue: DatabaseQueue
    nonisolated let documentsURL: URL
    private var observation: AnyDatabaseCancellable?
    private var debounceTask: Task<Void, Never>?
    private var isFlushing = false
    private var needsFlush = false
    private var editing: Set<Int64> = []
    private var tail: Task<Void, Never>?
    private static let debounce: Duration = .seconds(2)

    init(dbQueue: DatabaseQueue, documentsURL: URL) {
        self.dbQueue = dbQueue
        self.documentsURL = documentsURL
    }

    // MARK: Scheduling

    func start() {
        guard observation == nil else { return }
        observation = DatabaseRegionObservation(tracking: Table("pdfExportQueue")).start(
            in: dbQueue,
            onError: { error in DebugLog.write("pdf export observation failed: \(error.localizedDescription)") },
            onChange: { [weak self] _ in Task { await self?.scheduleFlush() } })
        scheduleFlush()
    }

    func setEditing(_ scoreID: Int64, _ isEditing: Bool) {
        if isEditing {
            editing.insert(scoreID)
        } else {
            editing.remove(scoreID)
            scheduleFlush()
        }
    }

    private func scheduleFlush() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            await self?.runFlush()
        }
    }

    private func runFlush() async {
        guard !isFlushing else {
            needsFlush = true
            return
        }
        isFlushing = true
        repeat {
            needsFlush = false
            await flush()
        } while needsFlush
        isFlushing = false
    }

    private func flush() async {
        let queued = (try? await dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT scoreID, queuedAt FROM pdfExportQueue")
                .map { (scoreID: $0["scoreID"] as Int64, queuedAt: $0["queuedAt"] as Double) }
        }) ?? []
        for entry in queued where !editing.contains(entry.scoreID) {
            do {
                let report = try await serialized { try await $0.export(scoreID: entry.scoreID) }
                DebugLog.write("pdf export \(report.path): \(report.annotationCount) annotations, \(report.bytesBefore) → \(report.bytesAfter) bytes")
            } catch is FileChangedDuringWrite {
                scheduleFlush()
                continue
            } catch {
                DebugLog.write("pdf export of score \(entry.scoreID) skipped: \(error.localizedDescription)")
            }
            _ = try? await dbQueue.write { db in
                try db.execute(
                    sql: "DELETE FROM pdfExportQueue WHERE scoreID = ? AND queuedAt = ?",
                    arguments: [entry.scoreID, entry.queuedAt])
            }
        }
    }

    /// Runs `body` after every earlier serialized operation, so exports and read-backs of a
    /// file never interleave across the actor's suspension points.
    private func serialized<T: Sendable>(_ body: @escaping @Sendable (PDFAnnotationSync) async throws -> T) async throws -> T {
        let previous = tail
        let task = Task {
            await previous?.value
            return try await body(self)
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: Entry points

    func writeNow(scoreID: Int64) async throws -> Report {
        try await serialized { try await $0.export(scoreID: scoreID) }
    }

    func writeAll() async {
        let ids = (try? await dbQueue.read { db in
            try Int64.fetchAll(db, sql: """
                SELECT DISTINCT annotationLayer.scoreID FROM annotationLayer
                JOIN score ON score.id = annotationLayer.scoreID WHERE score.deletedAt IS NULL
                """)
        }) ?? []
        DebugLog.write("writeAllAnnotations: \(ids.count) scores")
        var written = 0, failed = 0
        for (index, id) in ids.enumerated() {
            do {
                let report = try await writeNow(scoreID: id)
                written += 1
                DebugLog.write("writeAllAnnotations \(index + 1)/\(ids.count) \(report.path): \(report.annotationCount) annotations, \(report.bytesBefore) → \(report.bytesAfter)")
            } catch {
                failed += 1
                DebugLog.write("writeAllAnnotations \(index + 1)/\(ids.count) score \(id) skipped: \(error.localizedDescription)")
            }
        }
        DebugLog.write("writeAllAnnotations done: \(written) written, \(failed) skipped")
    }

    /// Called after a rescan found these scores' files changed on disk.
    func filesChanged(_ scoreIDs: [Int64]) async {
        for id in scoreIDs {
            do {
                try await serialized { try await $0.reconcileIfChanged(scoreID: id) }
            } catch {
                DebugLog.write("pdf read-back of score \(id) failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Writing

    private func export(scoreID: Int64) async throws -> Report {
        guard let score = try await dbQueue.read({ try Score.fetchOne($0, key: scoreID) }), !score.isDeleted else {
            throw PDFError("score \(scoreID) is not in the library")
        }
        let url = documentsURL.appendingPathComponent(score.filename)
        var clock = ContinuousClock.now
        func lap(_ stage: String) {
            let now = ContinuousClock.now
            DebugLog.write("pdf write \(score.filename): \(stage) \(now - clock)")
            clock = now
        }
        let stamp = try Self.stamp(of: url)
        let bytes = [UInt8](try Data(contentsOf: url, options: .alwaysMapped))
        let sha = Self.sha256(bytes)
        lap("read+hash")
        var state = try await dbQueue.read { try PDFExportState.fetchOne($0, key: scoreID) }
        if let existing = state, existing.writtenSHA != sha {
            try await reconcile(scoreID: scoreID, bytes: bytes, sha: sha, state: existing)
            state = try await dbQueue.read { try PDFExportState.fetchOne($0, key: scoreID) }
        }
        let baseLength = state.map { Int($0.baseLength) }.flatMap { $0 <= bytes.count ? $0 : nil } ?? bytes.count
        let base = Array(bytes[0..<baseLength])
        let file = try PDFFile(bytes: base)
        if let problem = file.encryptionProblem { throw PDFError("\(score.filename): \(problem)") }
        let pages = try file.pages()
        let baseScan = try PDFAnnotationScan(file: file)
        lap("parse")

        let snapshot = try await AnnotationStore(dbQueue: dbQueue).load(scoreID: scoreID)
        let built = await Self.drafts(for: snapshot, pageCount: pages.count)
        lap("drafts")
        if state == nil, built.annotations.isEmpty, !baseScan.ourNames.isEmpty {
            throw PDFError("\(score.filename) has Volti annotations this library does not know; left untouched")
        }
        let metadata = PDFMetadataDraft(
            title: score.title, author: score.composerList.first,
            keywords: (score.tagList + score.genreList).isEmpty ? nil : (score.tagList + score.genreList).joined(separator: ", "),
            pageLabels: score.firstPageNumber.map { PageNumbering(first: $0, count: pages.count).pdfLabels })
        let info = file.info
        let metadataMatches = info["Title"]?.text == metadata.title && info["Author"]?.text == metadata.author
            && info["Keywords"]?.text == metadata.keywords
            && (metadata.pageLabels == nil || file.resolve(file.catalog["PageLabels"]) == metadata.pageLabels)
        var output = base
        var count = 0
        var date = state?.writtenAt ?? Date()
        if !built.annotations.isEmpty || !baseScan.ourNames.isEmpty || !metadataMatches {
            let export = PDFAnnotationExport(layers: built.layers, annotations: built.annotations, metadata: metadata)
            let compressor = MemoizedCompressor()
            var result = try PDFAnnotationWriter.update(for: file, export: export, date: date, compress: compressor.compress)
            if state != nil, !Self.isPrefix(base, followedBy: result.data, of: bytes) {
                date = Date()
                result = try PDFAnnotationWriter.update(for: file, export: export, date: date, compress: compressor.compress)
            }
            output += [UInt8](result.data)
            count = result.annotationCount
            lap("write")
        }
        let report = Report(path: url.path, annotationCount: count, bytesBefore: bytes.count, bytesAfter: output.count)
        let unchanged = output.count == bytes.count && memcmp(output, bytes, bytes.count) == 0
        let newSHA = unchanged ? sha : Self.sha256(output)
        if !unchanged {
            try replace(url, with: output, pageCount: pages.count, expecting: stamp)
            lap("validate+replace")
        }
        let written = try Self.stamp(of: url)
        let writtenAt = date
        try await dbQueue.write { db in
            try db.execute(
                sql: "UPDATE score SET sha256 = ?, fileSize = ?, modifiedAt = ? WHERE id = ?",
                arguments: [newSHA, written.size, written.modified, scoreID])
            try PDFExportState(
                scoreID: scoreID, baseLength: Int64(baseLength), writtenSHA: newSHA,
                fingerprints: PDFExportState.json(built.fingerprints),
                layerVisibility: PDFExportState.json(built.visibility), writtenAt: writtenAt
            ).save(db)
        }
        return report
    }

    /// Writes beside the original, checks the result opens with the same page count, then swaps it in.
    private func replace(_ url: URL, with bytes: [UInt8], pageCount: Int, expecting stamp: FileStamp) throws {
        let fileManager = FileManager.default
        let directory = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fileManager.removeItem(at: directory) }
        let temporary = directory.appendingPathComponent(url.lastPathComponent)
        try Data(bytes).write(to: temporary)
        guard try PDFFile(bytes: bytes).pages().count == pageCount,
              let document = PDFDocument(url: temporary), document.pageCount == pageCount else {
            throw PDFError("the rewritten \(url.lastPathComponent) did not validate; original kept")
        }
        guard try Self.stamp(of: url) == stamp else { throw FileChangedDuringWrite() }
        _ = try fileManager.replaceItemAt(url, withItemAt: temporary)
    }

    struct Built: Sendable {
        var layers: [PDFLayerDraft] = []
        var annotations: [PDFAnnotationDraft] = []
        var fingerprints: [String: String] = [:]
        var visibility: [Int64: Bool] = [:]
    }

    private static func drafts(for snapshot: AnnotationSnapshot, pageCount: Int) async -> Built {
        let layers = snapshot.layers.sorted { ($0.isScoreLayer ? 0 : 1, $0.position, $0.id ?? 0) < ($1.isScoreLayer ? 0 : 1, $1.position, $1.id ?? 0) }
        var images: [DrawingKey: (draft: PDFAnnotationDraft, fingerprint: String)] = [:]
        for (key, data) in snapshot.images where key.page < pageCount {
            guard let image = RasterImage.decode(data), let encoded = AnnotationImageEncoder.encode(image) else { continue }
            let scale = AnnotationSpace.width / CGFloat(image.width)
            let rect = CGRect(x: encoded.crop.minX * scale, y: encoded.crop.minY * scale,
                              width: encoded.crop.width * scale, height: encoded.crop.height * scale)
            var draft = await AnnotationAppearance.imageDraft(encoded.image, in: rect)
            draft.name = await AnnotationAppearance.name(layerID: key.layerID, page: key.page, kind: "image")
            draft.layerID = key.layerID
            draft.page = key.page
            draft.contents = "Volti image layer"
            draft.stampName = "VoltiImage"
            images[key] = (draft, "image:\(data.count)")
        }
        let prepared = images
        return await MainActor.run {
            var built = Built()
            built.layers = layers.compactMap { layer in
                layer.id.map { PDFLayerDraft(id: $0, name: layer.name, isVisible: layer.isVisible) }
            }
            for page in 0..<pageCount {
                for layer in layers where layer.page == nil || layer.page == page {
                    guard let layerID = layer.id else { continue }
                    let key = DrawingKey(layerID: layerID, page: page)
                    var added: [(PDFAnnotationDraft, String)] = []
                    if let image = prepared[key] { added.append(image) }
                    if let data = snapshot.drawings[key], let drawing = try? PKDrawing(data: data) {
                        for (index, stroke) in drawing.strokes.enumerated() {
                            if let draft = AnnotationAppearance.ink(stroke, layerID: layerID, page: page, index: index) {
                                added.append((draft, AnnotationAppearance.fingerprint(stroke)))
                            }
                        }
                    }
                    for mark in snapshot.marks where mark.layerID == layerID && mark.page == page {
                        if let draft = AnnotationAppearance.mark(mark, layerID: layerID, page: page) {
                            added.append((draft, "mark:\(mark.id ?? 0)"))
                        }
                    }
                    for (draft, fingerprint) in added {
                        built.annotations.append(draft)
                        built.fingerprints[draft.name] = fingerprint
                        built.visibility[layerID] = layer.isVisible
                    }
                }
            }
            return built
        }
    }

    // MARK: Reading back

    private func reconcileIfChanged(scoreID: Int64) async throws {
        guard let state = try await dbQueue.read({ try PDFExportState.fetchOne($0, key: scoreID) }),
              let score = try await dbQueue.read({ try Score.fetchOne($0, key: scoreID) }), !score.isDeleted else { return }
        let bytes = [UInt8](try Data(contentsOf: documentsURL.appendingPathComponent(score.filename), options: .alwaysMapped))
        let sha = Self.sha256(bytes)
        guard sha != state.writtenSHA else { return }
        try await reconcile(scoreID: scoreID, bytes: bytes, sha: sha, state: state)
    }

    /// Another app changed the file. Our annotations it deleted are deleted here too, and layer
    /// visibility it changed is adopted; the next write appends after its changes. A file with
    /// neither our annotations nor our marker was replaced wholesale, so ours are written again.
    private func reconcile(scoreID: Int64, bytes: [UInt8], sha: String, state: PDFExportState) async throws {
        let scan = try PDFAnnotationScan(file: PDFFile(bytes: bytes))
        let present = scan.ourNames
        var fingerprints = state.fingerprintMap
        var visibility = state.visibilityMap
        let replaced = present.isEmpty && !scan.hasMarker
        let deleted = replaced ? [:] : fingerprints.filter { !present.contains($0.key) }
        let shown = replaced ? [:] : scan.layerVisibility.filter { id, visible in visibility[id].map { $0 != visible } ?? false }
        if !deleted.isEmpty { try await applyDeletions(deleted) }
        if !shown.isEmpty {
            try await dbQueue.write { db in
                for (id, visible) in shown {
                    try db.execute(sql: "UPDATE annotationLayer SET isVisible = ? WHERE id = ?", arguments: [visible, id])
                }
            }
        }
        for name in deleted.keys { fingerprints.removeValue(forKey: name) }
        visibility.merge(shown) { $1 }
        let updated = PDFExportState(
            scoreID: scoreID, baseLength: Int64(bytes.count), writtenSHA: sha,
            fingerprints: PDFExportState.json(fingerprints), layerVisibility: PDFExportState.json(visibility),
            writtenAt: state.writtenAt)
        try await dbQueue.write { db in
            try updated.save(db)
            if replaced {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO pdfExportQueue (scoreID, queuedAt) VALUES (?, julianday('now') * 86400.0)",
                    arguments: [scoreID])
            }
        }
        DebugLog.write("pdf read-back of score \(scoreID): \(replaced ? "file replaced, rewriting" : "\(deleted.count) deleted, \(shown.count) layer visibility changes")")
    }

    private func applyDeletions(_ deleted: [String: String]) async throws {
        var strokes: [DrawingKey: Set<String>] = [:]
        var marks: [Int64] = []
        var images: [DrawingKey] = []
        for (name, fingerprint) in deleted {
            let parts = name.dropFirst(PDFAnnotationWriter.namePrefix.count).split(separator: ":")
            guard parts.count >= 3, let layerID = Int64(parts[0]), let page = Int(parts[1]) else { continue }
            let key = DrawingKey(layerID: layerID, page: page)
            switch parts[2] {
            case "ink": strokes[key, default: []].insert(fingerprint)
            case "mark": if parts.count > 3, let id = Int64(parts[3]) { marks.append(id) }
            case "image": images.append(key)
            default: break
            }
        }
        let store = AnnotationStore(dbQueue: dbQueue)
        let removals = strokes
        let drawingData = try await dbQueue.read { db in
            try removals.keys.reduce(into: [DrawingKey: Data]()) { result, key in
                result[key] = try Data.fetchOne(
                    db, sql: "SELECT data FROM annotationDrawing WHERE layerID = ? AND page = ?", arguments: [key.layerID, key.page])
            }
        }
        let pruned = await MainActor.run {
            drawingData.reduce(into: [DrawingKey: Data?]()) { result, entry in
                guard let drawing = try? PKDrawing(data: entry.value), let removed = removals[entry.key] else { return }
                let kept = drawing.strokes.filter { !removed.contains(AnnotationAppearance.fingerprint($0)) }
                result[entry.key] = kept.isEmpty ? Data?.none : PKDrawing(strokes: kept).dataRepresentation()
            }
        }
        for (key, data) in pruned { try store.saveDrawing(data, key: key) }
        for id in marks { try store.deleteMark(id: id) }
        for key in images { try store.saveImage(nil, key: key) }
    }

    // MARK: Files

    /// An unchanged write is recognised by rebuilding it with the previous date, so the same
    /// streams are compressed twice; this keeps the second pass cheap.
    private final class MemoizedCompressor {
        private var results: [Data: Data?] = [:]

        func compress(_ data: Data) -> Data? {
            if let known = results[data] { return known }
            let compressed = PDFAnnotationSync.deflate(data)
            results[data] = compressed
            return compressed
        }
    }

    struct FileStamp: Equatable, Sendable {
        var size: Int64
        var modified: Date
    }

    private static func stamp(of url: URL) throws -> FileStamp {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return FileStamp(size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast)
    }

    private static func isPrefix(_ base: [UInt8], followedBy tail: Data, of bytes: [UInt8]) -> Bool {
        guard base.count + tail.count == bytes.count else { return false }
        return bytes.withUnsafeBytes { whole in
            tail.withUnsafeBytes { suffix in
                memcmp(whole.baseAddress!, base, base.count) == 0
                    && (tail.isEmpty || memcmp(whole.baseAddress! + base.count, suffix.baseAddress!, tail.count) == 0)
            }
        }
    }

    private static func sha256(_ bytes: [UInt8]) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// zlib-wrapped deflate, as `/FlateDecode` expects.
    static func deflate(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 1024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        var result = Data([0x78, 0x9C])
        result.append(output.prefix(written))
        result.append(contentsOf: PDFFlate.adler32BigEndian(data))
        return result
    }
}
