import Foundation
import GRDB

struct ShareImportResult: Sendable {
    /// Distinct scores in order of first appearance. The setlist retains every occurrence.
    let scores: [Score]
    let setlist: Setlist?
    let missing: [String]
}

enum ShareCollision: Sendable {
    case keepBoth, fail, preferExisting
    /// Use the included version without replacing local work.
    case preferIncluded, duplicateOccurrences
}

extension ScoreStore {
    func existingShareList(named title: String) async throws -> ShareListSnapshot? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return try await dbQueue.read { db in try CollectionsStore.shareList(named: name, in: db) }
    }

    /// Only a setlist with embedded scores has a choice of versions.
    /// Match active local filenames, never titles or equal PDF contents.
    func shareCollisions(_ share: ForScoreShare) async throws -> [String: Score] {
        guard share.format == .includeScores else { return [:] }
        return try await shareMatches(share.entries.compactMap(\.filename))
    }

    /// Parse with ForScoreShare first. Archived lists need their name supplied
    /// by the caller. No source URL or security-scoped access survives parsing.
    func importShare(_ share: ForScoreShare, setlistTitle: String? = nil,
                     collision: ShareCollision, replacing original: ShareListSnapshot? = nil,
                     promptedMatches: [String: Score]? = nil) async throws -> ShareImportResult {
        // List-only formats and explicit version choices share a verified lookup.
        let compareVersions = share.format == .includeScores && collision != .keepBoth && collision != .fail
        // Bind the user's answer to the documents that triggered the prompt.
        // A fresh lookup by filename could select an unrelated replacement.
        let matches: [String: Score]
        if compareVersions, let promptedMatches {
            matches = promptedMatches
        } else {
            let names = share.entries.compactMap { compareVersions || $0.pdfData == nil ? $0.filename : nil }
            matches = try await shareMatches(names)
        }
        let separate = collision == .duplicateOccurrences && compareVersions ? Set(matches.keys) : []
        let files = try share.distinctFiles(separating: separate)
        let list: ForScoreSetlist?
        if share.format == .score {
            guard original == nil else { throw CollectionsStore.ItemError.invalid }
            list = nil
        } else {
            guard let title = (setlistTitle ?? share.title)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty, !title.utf8.contains(0) else {
                throw PlistError(message: "A setlist name is required.")
            }
            list = ForScoreSetlist(name: title, entries: share.entries.map {
                ForScoreSetlistEntry(title: $0.title, filename: $0.importKey(separating: separate))
            })
        }

        // Duplicate occurrences use UUID keys. Validate each matched filename
        // once, even if no imported row will link to that local score.
        let sources = try matches.mapValues { score in
            try Task.checkCancellation()
            let source = try CopySource(score, store: self, offset: 0)
            try verifyBytes(of: score, file: source.file)
            return source
        }
        let existing = Set(try files.compactMap { item -> String? in
            try Task.checkCancellation()
            guard let score = matches[item.key] else { return nil }
            if collision == .preferIncluded, let data = item.entry.pdfData {
                // A title alone doesn't replace local metadata or native layers.
                // A local legacy prefix hides the final PDF revision even when
                // the full on-disk digest matches the included file.
                guard score.legacyPDFLength == nil, item.entry.metadata == nil, item.entry.annotations == .init(),
                      FileHash.sha256(of: data) == score.sha256 else { return nil }
            }
            return item.key
        })
        let directory = try stagingFolder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let staged = try files.compactMap { item -> StagedShareScore? in
            try Task.checkCancellation()
            guard !existing.contains(item.key), let data = item.entry.pdfData else { return nil }
            // An embedded PDF is the source, including all third-party or Volti
            // annotations. Reconstructing them from appearance streams would lose
            // native details. New local edits live separately in AnnotationStore.
            let url = directory.appendingPathComponent(UUID().uuidString)
            try data.write(to: url, options: .withoutOverwriting)
            let scan = try ScannedFile(file: DiskFile(url: url))
            guard scan.pageCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let annotations = item.entry.annotations
            guard annotations.buttons.allSatisfy({ $0.fits(pageCount: scan.pageCount) }) else { throw ForScoreButton.invalid }
            let drawings = annotations.images.keys.map { ForScoreBackup.PageDrawing(filename: item.name, page: $0) }
            let layers = try ForScoreImportLayers.prepare(pdf: data, drawings: drawings, texts: annotations.texts) { drawing in
                guard let image = annotations.images[drawing.page] else { throw CocoaError(.fileReadCorruptFile) }
                return [ForScoreBackup.flatLayer(image)]
            }
            return StagedShareScore(key: item.key, filename: item.name, title: item.entry.title, metadata: item.entry.metadata,
                                    scan: scan, layers: layers, buttons: annotations.buttons)
        }

        return try await scanner.movingFiles(in: self) { db, move in
            var byKey: [String: Score] = [:]
            for (name, source) in sources {
                let current = try source.current(in: db, store: self)
                if existing.contains(name) { byKey[name] = current }
            }
            let reserved = try Score.reservedFilenames(in: db)
            if compareVersions {
                // Check before inserting anything. A numbered copy we create
                // here can itself have the name of a later archive entry.
                for name in Set(staged.map(\.filename)) where matches[name] == nil && reserved.contains(name) {
                    if try Score.available.filter(Column("filename") == name).fetchCount(db) > 0 {
                        throw CocoaError(.fileReadUnknown)
                    }
                }
            }
            var destinations = ScoreDestinations(directory: self.documentsURL, reserving: reserved)
            for item in staged {
                let target = destinations.reserve(item.filename)
                if collision == .fail && target.lastPathComponent != item.filename { throw CocoaError(.fileWriteFileExists) }
                var score = try item.scan.publish(to: target, move: move)
                score.title = item.title
                item.metadata?.apply(to: &score)
                try score.insert(db)
                guard let id = score.id else { throw CocoaError(.fileWriteUnknown) }
                try item.layers.replace(scoreID: id, in: db)
                for button in item.buttons {
                    var row = button.record(scoreID: id)
                    try row.insert(db)
                }
                byKey[item.key] = score
            }
            let scores = files.compactMap { byKey[$0.key] }
            guard let list else { return ShareImportResult(scores: scores, setlist: nil, missing: []) }
            let title = original == nil ? try CollectionsStore.availableTitle(list.name, alwaysNumber: false, in: db) : list.name
            if collision == .fail && title != list.name { throw CocoaError(.fileWriteFileExists) }
            let resolved = list.resolve(scoreIDs: byKey.compactMapValues(\.id))
            let setlist = try CollectionsStore.insertImportedSetlist(
                title: title, entries: resolved.items, replacing: original, in: db)
            // Reused scores bypass the score insertion trigger. An overwrite
            // from All Libraries still belongs to the original list's library.
            guard let listID = setlist.id else { throw CollectionsStore.ItemError.invalid }
            try CollectionsStore.fileSetlistScores(listID, in: db)
            return ShareImportResult(scores: scores, setlist: setlist, missing: resolved.missing)
        }
    }

    private func shareMatches(_ names: [String]) async throws -> [String: Score] {
        guard !names.isEmpty else { return [:] }
        let wanted = Set(names)
        let available = try await dbQueue.read { try Score.available.fetchAll($0) }
        var matches: [String: Score] = [:]
        for score in available where wanted.contains(score.filename) {
            guard FileManager.default.fileExists(atPath: fileURL(for: score).path) else { continue }
            guard matches[score.filename] == nil else { throw CocoaError(.fileReadUnknown) }
            matches[score.filename] = score
        }
        return matches
    }
}

private struct StagedShareScore: Sendable {
    let key: String
    let filename: String
    let title: String
    let metadata: ForScoreMetadata?
    let scan: ScannedFile
    let layers: ForScoreImportLayers
    let buttons: [ForScoreButton]
}

private extension ForScoreShare.Entry {
    /// Occurrence IDs are unique UUIDs in validated archives, disjoint from
    /// filenames ending in .pdf. They are lookup keys only, never disk paths.
    func importKey(separating names: Set<String>) -> String? {
        guard let filename, names.contains(filename) else { return filename }
        return identifier?.uuidString
    }
}

private extension ForScoreShare {
    /// Reject inconsistent records even when Duplicate Score requests
    /// separate copies for each occurrence of a colliding filename.
    func distinctFiles(separating names: Set<String>) throws -> [(key: String, name: String, entry: Entry)] {
        var byName: [String: Entry] = [:]
        var files: [(String, String, Entry)] = []
        for entry in entries {
            guard let filename = entry.filename, let key = entry.importKey(separating: names) else { continue }
            if let first = byName[filename] {
                if first.pdfData != nil && (entry.pdfData != first.pdfData || entry.title != first.title ||
                                            entry.metadata != first.metadata || entry.annotations != first.annotations) {
                    throw PlistError(message: "Conflicting records for “\(filename)”.")
                }
                if !names.contains(filename) { continue }
            } else {
                byName[filename] = entry
            }
            files.append((key, filename, entry))
        }
        return files
    }
}
