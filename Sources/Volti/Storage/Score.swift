import Foundation
import GRDB

struct Score: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "score"

    var id: Int64?
    var filename: String
    var title: String
    var composer: String?
    var pageCount: Int
    var addedAt: Date
    var lastOpenedAt: Date?
    var lastPage: Int
    var lastHalf: Int = 0
    var sha256: String
    /// End of the original bytes in a file previously updated in place by Volti.
    var legacyPDFLength: Int64?
    var fileSize: Int64
    var modifiedAt: Date
    var dropboxAccountID: String? = nil
    var dropboxFileID: String? = nil
    var dropboxPath: String? = nil
    var dropboxRev: String? = nil
    var dropboxContentHash: String? = nil
    var dropboxRemoteDeleted: Bool = false
    var genres: String? = nil
    var tags: String? = nil
    var labels: String? = nil
    var reference: String? = nil
    var rating: Int = 0
    var difficulty: Int = 0
    var durationSeconds: Int? = nil
    var tempo: Int? = nil
    var musicalKey: String? = nil
    var coverPage: Int = 0
    var firstPageNumber: Int?
    var marginZoom: Double = 1
    var audioFilename: String? = nil
    var midiProgram: Int? = nil
    var midiChannel: Int? = nil
    var deletedAt: Date? = nil
    /// Last physical name if absent. Keep the row and all its dependent data.
    var missingFilename: String?
    // An older library must establish these by matching the original bytes.
    var fileIdentity: String?
    var fileChange: String?

    static var available: QueryInterfaceRequest<Score> {
        filter(Column("deletedAt") == nil && Column("missingFilename") == nil)
    }

    /// Apply only the user's changes. A rescan may have moved or hidden the score since editing began.
    static func saveMetadata(_ edited: [Score], originals: [Score], in db: Database) throws {
        let previous = Dictionary(originals.compactMap { score in score.id.map { ($0, score) } },
                                  uniquingKeysWith: { first, _ in first })
        for score in edited {
            guard let id = score.id, let original = previous[id] else {
                throw RecordError.recordNotFound(databaseTableName: databaseTableName, key: ["id": score.id.databaseValue])
            }
            try score.updateChanges(db, from: original)
        }
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }

    var sortableTitle: String { SortKey.title(title) }
}

extension Score {
    var isDeleted: Bool { deletedAt != nil }
    var numbering: PageNumbering { PageNumbering(first: firstPageNumber, count: pageCount) }

    /// Byte-identical files may expose different revisions after a legacy export was imported.
    func pdfPageKey(_ page: Int) -> String {
        "\(sha256)-\(legacyPDFLength ?? fileSize)-p\(page)"
    }

    var composerList: [String] { Self.values(in: composer) }
    var genreList: [String] { Self.values(in: genres) }
    var tagList: [String] { Self.values(in: tags) }
    var labelList: [String] { Self.values(in: labels) }

    static func values(in field: String?) -> [String] {
        (field ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var fileSizeText: String { ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) }
}

struct PageFlag: Codable, Identifiable, Hashable, FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "pageFlag"

    var id: Int64?
    var scoreID: Int64
    var page: Int
    var createdAt: Date

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
