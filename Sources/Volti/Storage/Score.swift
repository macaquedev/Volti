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
    var pitchSetting: String? = nil
    var coverPage: Int = 0
    var firstPageNumber: Int?
    var marginZoom: Double = 1
    var audioData: Data? = nil
    var midiProgram: Int? = nil
    var midiChannel: Int? = nil
    var midiData: Data? = nil
    var deletedAt: Date? = nil
    /// Last physical name if absent. Keep the row and all its dependent data.
    var missingFilename: String?
    // An older library must establish these by matching the original bytes.
    var fileIdentity: String?
    var fileChange: String?

    // Virtual entries share the paper and marks of one physical score.
    var bookmarkID: Int64?
    var parentScoreID: Int64?
    var parentFilename: String?
    var parentAddedAt: Date?
    var bookmarkStart: Int?
    var bookmarkEnd: Int?

    var isBookmark: Bool { bookmarkID != nil }
    var isItemBookmark: Bool { isBookmark && bookmarkEnd != nil }
    var documentID: Int64? { parentScoreID ?? id }
    var documentFilename: String { parentFilename ?? filename }
    var documentAddedAt: Date { parentAddedAt ?? addedAt }
    var documentOffset: Int { bookmarkStart ?? 0 }
    /// List selections and forward turns start at the beginning of an
    /// entry. A Page bookmark is a destination in the full document.
    var readerStartPage: Int { isBookmark && !isItemBookmark ? documentOffset : 0 }

    var documentRange: Range<Int> {
        guard documentOffset >= 0, pageCount >= 0, pageCount <= Int.max - documentOffset else { return 0..<0 }
        return documentOffset..<(documentOffset + pageCount)
    }

    /// Convert a zero-based page in the entry to a sheet in the original PDF.
    /// Split reader frames must first go through ReaderPageMap.
    func physicalPage(forRelativePage page: Int) -> Int? {
        let range = documentRange
        guard page >= 0, page < range.count else { return nil }
        if isBookmark {
            guard parentScoreID != nil, let start = bookmarkStart,
                  range.last == (bookmarkEnd ?? start) else { return nil }
        }
        return range.lowerBound + page
    }

    static var available: QueryInterfaceRequest<Score> {
        availableEntries.filter(Column("bookmarkID") == nil)
    }

    static var availableEntries: QueryInterfaceRequest<Score> {
        filter(Column("deletedAt") == nil && Column("missingFilename") == nil)
            .filter(Column("bookmarkID") == nil || Column("pageCount") > 0)
    }

    /// A previously resolved ID alone cannot identify a document after
    /// a rescan, a new Dropbox revision, or a restored library.
    func currentDocument(in db: Database) throws -> Score {
        guard let id, let current = try Score.availableEntries.filter(Column("id") == id).fetchOne(db),
              current.filename == filename, current.sha256 == sha256,
              current.addedAt == Date.fromDatabaseValue(addedAt.databaseValue),
              current.legacyPDFLength == legacyPDFLength,
              current.bookmarkID == bookmarkID, current.parentScoreID == parentScoreID,
              current.bookmarkStart == bookmarkStart, current.bookmarkEnd == bookmarkEnd
        else { throw CocoaError(.fileReadUnknown) }
        if isBookmark {
            guard let parentScoreID, let parentAddedAt, let bookmarkStart, current.pageCount == pageCount,
                  let parent = try Score.available.filter(Column("id") == parentScoreID).fetchOne(db),
                  parent.filename == parentFilename, parent.filename == current.parentFilename,
                  parent.addedAt == Date.fromDatabaseValue(parentAddedAt.databaseValue),
                  parent.addedAt == current.parentAddedAt, parent.sha256 == sha256,
                  parent.legacyPDFLength == legacyPDFLength, bookmarkStart >= 0,
                  documentRange.last == (bookmarkEnd ?? bookmarkStart),
                  documentRange.upperBound <= parent.pageCount else { throw CocoaError(.fileReadUnknown) }
        }
        return current
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
        // A reader can open this score before the library observer reloads it.
        // Match the precision of the persisted date used to identify this PDF.
        addedAt = Date.fromDatabaseValue(addedAt.databaseValue) ?? addedAt
    }

    var sortableTitle: String { SortKey.title(title) }
}

extension Score {
    /// Compare the stored values before saving. Different damaged payloads
    /// or incomplete legacy pairs can decode to the same empty draft.
    func hasSameStoredMIDI(as other: Score) -> Bool {
        midiData == other.midiData && midiProgram == other.midiProgram && midiChannel == other.midiChannel
    }

    /// Only absent storage is an editable empty draft. Preserve the batch
    /// guard for noncanonical empty payloads as well as unreadable commands.
    var midiDraft: ScoreMIDI? {
        if let midiData {
            guard let decoded = try? JSONDecoder().decode(ScoreMIDI.self, from: midiData),
                  decoded != ScoreMIDI(), Set(decoded.send.map(\.id)).count == decoded.send.count else { return nil }
            return decoded
        }
        if midiChannel == nil && midiProgram == nil { return ScoreMIDI() }
        // Legacy libraries used the same program change to open and send.
        guard let midiChannel, (1...16).contains(midiChannel),
              let midiProgram, (0...127).contains(midiProgram) else { return nil }
        var open = MIDICommand(kind: .program)
        open.channel = midiChannel
        open.program = midiProgram
        // Fixed row identities keep repeated reads of a legacy score equal.
        open.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        var send = open
        send.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        return ScoreMIDI(open: open, send: [send])
    }

    var midi: ScoreMIDI {
        get { midiDraft ?? ScoreMIDI() }
        set {
            if newValue == ScoreMIDI() {
                midiData = nil
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                guard let data = try? encoder.encode(newValue) else { return }
                midiData = data
            }
            midiProgram = nil
            midiChannel = nil
        }
    }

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
