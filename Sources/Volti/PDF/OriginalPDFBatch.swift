import Foundation
import GRDB

/// ShareLink can request its items in any order, or simultaneously. Verify
/// every score before exposing the first one, then serve one immutable result.
actor OriginalPDFBatch {
    struct File: Sendable {
        let filename: String
        let data: Data
    }

    private let store: ScoreStore
    private let scores: [Score]
    private var result: Result<[File], Error>?

    init(_ scores: [Score], in store: ScoreStore) {
        self.store = store
        self.scores = scores
    }

    func files() throws -> [File] {
        if let result { return try result.get() }
        let prepared = Result { try prepare() }
        result = prepared
        return try prepared.get()
    }

    private func prepare() throws -> [File] {
        guard !scores.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
        var sources: [CopySource] = []
        let files = try scores.map { score in
            try Task.checkCancellation()
            guard score.filename == (score.filename as NSString).lastPathComponent else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            let source = try CopySource(score, store: store, offset: 0)
            sources.append(source)
            let data = try store.pdfSource(for: score).data()
            // Only map private snapshots. Mapping library files would let
            // outside changes affect bytes after the digest was checked.
            return File(filename: source.file.name, data: scores.count == 1 ? data : try Self.snapshot(data))
        }
        try store.dbQueue.read { [store, sources] db in
            for source in sources {
                try Task.checkCancellation()
                _ = try source.current(in: db, store: store)
            }
        }
        return files
    }

    /// Keep a large selection off the heap. The anonymous mapping stays
    /// valid after unlinking and is released with the last provider.
    private static func snapshot(_ data: Data) throws -> Data {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        return try Data(contentsOf: temporary, options: .alwaysMapped)
    }
}
