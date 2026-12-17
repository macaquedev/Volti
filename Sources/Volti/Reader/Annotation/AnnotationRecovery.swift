import Foundation

/// Protect uncommitted edits on backgrounding or after a failed save at disconnect.
/// Independent of the library database, which may itself have been replaced.
struct AnnotationRecovery: Sendable {
    let folder: URL

    static let local = Self(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Annotation Recovery", isDirectory: true))

    private struct MarkerChange: Codable {
        let original: ReaderStorage.Marker
        let edit: ReaderStorage.Marker.Edit
    }

    private struct Draft: Codable {
        let document: AnnotationDocument
        let baseline: AnnotationSnapshot
        let edited: AnnotationSnapshot
        // Absent in older journals and for ordinary drawing-only sessions.
        let markers: [MarkerChange]?

        func stagedMarkers() throws -> ReaderStorage.MarkerDraft {
            var staged = ReaderStorage.MarkerDraft()
            guard let markers else { return staged }
            guard !markers.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            for change in markers {
                let original = change.original
                // Reuse stage's coordinate checks. Never accept duplicates,
                // no-op moves or edits reinterpreted against another row.
                guard staged.changes[original] == nil,
                      staged.stage(change.edit, on: original, isCurrent: { $0 == original }),
                      staged.changes[original] != nil else { throw CocoaError(.fileReadCorruptFile) }
            }
            return staged
        }
    }

    enum Match: Equatable {
        case none, conflict
        case resume(UUID, AnnotationSnapshot, ReaderStorage.MarkerDraft = .init())
    }

    private func url(for document: AnnotationDocument, id: UUID) -> URL {
        folder.appendingPathComponent("\(document.scoreID)-\(id.uuidString).plist")
    }

    func preserve(_ edited: AnnotationSnapshot, for document: AnnotationDocument,
                  replacing baseline: AnnotationSnapshot, id: UUID, markers: ReaderStorage.MarkerDraft = .init()) throws {
        let changes = markers.changes.map { MarkerChange(original: $0.key, edit: $0.value) }
        let draft = Draft(document: document, baseline: baseline, edited: edited,
                          markers: changes.isEmpty ? nil : changes)
        let data = try PropertyListEncoder().encode(draft)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url(for: document, id: id), options: .atomic)
    }

    /// Never silently apply a draft to a different paper, clone, or layer graph.
    func find(for document: AnnotationDocument, baseline: AnnotationSnapshot,
              validatingMarkers: (ReaderStorage.MarkerDraft) throws -> Bool = { _ in false }) throws -> Match {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        catch CocoaError.fileReadNoSuchFile { return .none }
        let prefix = "\(document.scoreID)-"
        var result = Match.none
        var readError: Error?
        for name in names.sorted() where name.hasPrefix(prefix) && name.hasSuffix(".plist") {
            guard let id = UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(6))) else { continue }
            let draft: Draft
            let markers: ReaderStorage.MarkerDraft
            do {
                let data = try Data(contentsOf: url(for: document, id: id))
                draft = try PropertyListDecoder().decode(Draft.self, from: data)
                markers = try draft.stagedMarkers()
            } catch {
                // A damaged journal must not hide another window's recoverable draft.
                readError = error
                continue
            }
            if draft.document == document && draft.baseline == baseline {
                if try markers.isEmpty || validatingMarkers(markers) {
                    return .resume(id, draft.edited, markers)
                }
            }
            result = .conflict
        }
        if let readError { throw readError }
        return result
    }

    func remove(for document: AnnotationDocument, id: UUID) throws {
        try FileManager.default.removeItem(at: url(for: document, id: id))
    }
}
