import Foundation

/// Protect uncommitted edits on backgrounding or after a failed save at disconnect.
/// Independent of the library database, which may itself have been replaced.
struct AnnotationRecovery: Sendable {
    let folder: URL

    static let local = Self(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Annotation Recovery", isDirectory: true))

    private struct Draft: Codable {
        let document: AnnotationDocument
        let baseline: AnnotationSnapshot
        let edited: AnnotationSnapshot
    }

    enum Match: Equatable {
        case none, conflict
        case resume(UUID, AnnotationSnapshot)
    }

    private func url(for document: AnnotationDocument, id: UUID) -> URL {
        folder.appendingPathComponent("\(document.scoreID)-\(id.uuidString).plist")
    }

    func preserve(_ edited: AnnotationSnapshot, for document: AnnotationDocument,
                  replacing baseline: AnnotationSnapshot, id: UUID) throws {
        let draft = Draft(document: document, baseline: baseline, edited: edited)
        let data = try PropertyListEncoder().encode(draft)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url(for: document, id: id), options: .atomic)
    }

    /// Never silently apply a draft to a different paper, clone, or layer graph.
    func find(for document: AnnotationDocument, baseline: AnnotationSnapshot) throws -> Match {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        catch CocoaError.fileReadNoSuchFile { return .none }
        let prefix = "\(document.scoreID)-"
        var result = Match.none
        var readError: Error?
        for name in names.sorted() where name.hasPrefix(prefix) && name.hasSuffix(".plist") {
            guard let id = UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(6))) else { continue }
            let draft: Draft
            do {
                let data = try Data(contentsOf: url(for: document, id: id))
                draft = try PropertyListDecoder().decode(Draft.self, from: data)
            } catch {
                // A damaged journal must not hide another window's recoverable draft.
                readError = error
                continue
            }
            if draft.document == document && draft.baseline == baseline {
                return .resume(id, draft.edited)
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
