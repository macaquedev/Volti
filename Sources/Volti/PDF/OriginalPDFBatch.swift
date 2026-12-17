import Foundation
import GRDB

extension Score {
    /// Physical names are fixed. Reserve them before deriving any bookmark
    /// names so the result doesn't depend on where the parent appears.
    struct ExportNames {
        private var reserved: Set<String>

        init(reserving scores: some Sequence<Score>) {
            reserved = Set(scores.lazy.filter { !$0.isBookmark }.map { GeneratedPDF.filenameKey($0.filename) })
        }

        mutating func reserve(_ score: Score) -> String {
            guard score.isBookmark else { return score.filename }
            let parent = score.parentFilename.map(GeneratedPDF.filenameKey)
            let name = GeneratedPDF.filename(named: score.title.replacingOccurrences(of: "\\", with: "-"))
            let stem = String(name.dropLast(4))
            var number = 1
            var candidate = name
            while true {
                // Truncation can make the first numbered variant equal the parent.
                let key = GeneratedPDF.filenameKey(candidate)
                if key != parent, reserved.insert(key).inserted { return candidate }
                number += 1
                candidate = GeneratedPDF.filename(stem: stem, extension: "pdf", copyNumber: number)
            }
        }
    }

    var exportPDFFilename: String {
        var names = ExportNames(reserving: [])
        return names.reserve(self)
    }
}

/// ShareLink can request its items in any order, or simultaneously. Verify
/// every score before exposing the first one, then serve one immutable result.
actor OriginalPDFBatch {
    struct File: Sendable {
        let filename: String
        let data: Data
    }

    nonisolated let filenames: [String]
    private let store: ScoreStore
    private let scores: [Score]
    private var result: Result<[File], Error>?

    init(_ scores: [Score], in store: ScoreStore) {
        self.store = store
        self.scores = scores
        var names = Score.ExportNames(reserving: scores)
        filenames = scores.map { names.reserve($0) }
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
        let files = try zip(scores, filenames).map { score, filename in
            try Task.checkCancellation()
            guard filename == (filename as NSString).lastPathComponent else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            if !score.isBookmark {
                sources.append(try CopySource(score, store: store, offset: 0))
            }
            let data = try store.pdfSource(for: score).data()
            // Only map private snapshots. Mapping library files would let
            // outside changes affect bytes after the digest was checked.
            return File(filename: filename, data: scores.count == 1 ? data : try Self.snapshot(data))
        }
        try store.dbQueue.read { [store, sources, scores] db in
            for score in scores where score.isBookmark {
                try Task.checkCancellation()
                _ = try score.currentDocument(in: db)
            }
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
