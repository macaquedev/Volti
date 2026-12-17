import Foundation

/// A draft maps columns once for the entire index. Record positions exclude
/// skipped rows. Page numbers stay one-based until validated for the parent PDF.
struct BookmarkIndex: Sendable {
    enum Field: String, CaseIterable, Sendable {
        case title = "Title", start = "Start Page", end = "End Page"
        case composers = "Composers", genres = "Genres", tags = "Tags", labels = "Labels"
        case reference = "Reference", rating = "Rating", difficulty = "Difficulty"
        case range = "Start Page/End Page"

        /// Nil rejects an invalid mapping. An empty cell leaves optional metadata unset.
        func mappedValue(_ source: String) -> String? {
            guard !source.contains("\0") else { return nil }
            if self == .title { return source }
            let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, self == .rating || self == .difficulty else { return text }
            guard let number = Int(text) else { return nil }
            let maximum = self == .rating ? 5 : 3
            // The index editor resets a fourth difficulty level to zero.
            if self == .difficulty, number == maximum + 1 { return "0" }
            return (0...maximum).contains(number) ? String(number) : nil
        }
    }

    private let rows: [[String]]
    private(set) var columns: [Int: Field] = [:]
    var header = 0 {
        didSet {
            header = min(max(0, header), rows.count - footer - 1)
            record = 0
        }
    }
    var footer = 0 {
        didSet {
            footer = min(max(0, footer), rows.count - header - 1)
            record = min(record, count - 1)
        }
    }
    var offset = 0
    var record = 0 { didSet { record = min(max(0, record), count - 1) } }

    var count: Int { rows.count - header - footer }
    var current: [String] { rows[header + record] }
    var canSave: Bool { columns.values.contains(.title) && startColumn != nil }

    private var startColumn: Int? {
        columns.first { $0.value == .start || $0.value == .range }?.key
    }

    @concurrent static func load(_ file: DiskFile) async throws -> BookmarkIndex {
        let directory = BookmarkIndexDirectory(directory: file.url.deletingLastPathComponent())
        let format = try directory.validate(file)
        let text = try String(contentsOf: file.url, encoding: .utf8)
        try directory.validate(file)
        let rows = format.parse(text)
        guard !rows.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return BookmarkIndex(rows: rows)
    }

    func choices(for column: Int) -> [Field] {
        Field.allCases.filter { columns[column] == $0 || !columns.values.contains($0) }
    }

    mutating func assign(_ field: Field?, to column: Int) {
        if let field, !choices(for: column).contains(field) { return }
        // A combined column owns both endpoints. Assigning only one elsewhere
        // leaves the opposite endpoint on the original column.
        if field == .range {
            columns = columns.filter { $0.value != .start && $0.value != .end }
        } else if field == .start || field == .end, let combined = columns.first(where: { $0.value == .range })?.key {
            columns[combined] = field == .start ? .end : .start
        }
        columns[column] = field
    }

    private func number(_ value: String) -> Int? {
        guard let raw = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let (result, overflow) = raw.addingReportingOverflow(offset)
        return overflow ? nil : result
    }

    func display(_ column: Int) -> String {
        guard current.indices.contains(column) else { return "" }
        guard let field = columns[column], let value = field.mappedValue(current[column]) else {
            return current[column]
        }
        guard field == .start || field == .end || field == .range,
              let page = number(value) else { return value }
        return String(page)
    }

    private func page(_ value: String, limit: Int) -> Int? {
        guard let page = number(value), page > 0, page <= limit else { return nil }
        return page - 1
    }

    func preview(pageCount: Int) -> Int? {
        guard let start = startColumn, current.indices.contains(start) else { return nil }
        return page(current[start], limit: pageCount)
    }

    private struct InvalidRecord: LocalizedError {
        let number: Int
        var metadata = false
        var errorDescription: String? {
            if metadata {
                return "Check the metadata in record \(number). No bookmarks were added."
            }
            return "Check the title and page numbers in record \(number). No bookmarks were added."
        }
    }

    enum PageMetadata { case keep, discard }
    struct IncompatibleMetadata: Error {}

    func entries(pageCount: Int, pageMetadata: PageMetadata? = nil) throws -> [BookmarkIndexEntry] {
        let fields = Dictionary(uniqueKeysWithValues: columns.map { ($1, $0) })
        guard let title = fields[.title], let start = startColumn else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let combined = fields[.range] != nil
        let records = rows.dropFirst(header).dropLast(footer)
        var entries: [BookmarkIndexEntry] = try records.enumerated().compactMap { position, row in
            let invalid = InvalidRecord(number: position + 1)
            guard fields.values.allSatisfy(row.indices.contains),
                  let name = Field.title.mappedValue(row[title]),
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid }
            guard let first = page(row[start], limit: pageCount) else {
                // The combined field skips unrecognized page values while
                // separate page columns validate the whole batch.
                if combined { return nil }
                throw invalid
            }
            let badMetadata = InvalidRecord(number: position + 1, metadata: true)
            func value(_ field: Field) throws -> String? {
                guard let column = fields[field] else { return nil }
                guard let text = field.mappedValue(row[column]) else { throw badMetadata }
                return text.isEmpty ? nil : text
            }
            var last: Int? = combined ? first : nil
            if let end = try value(.end) {
                guard let number = page(end, limit: pageCount) else { throw invalid }
                // A valid end before the start imports as a Page, like a blank end.
                if number >= first { last = number }
            }
            return try BookmarkIndexEntry(
                title: name, start: first, end: last,
                composer: value(.composers), genres: value(.genres), tags: value(.tags), labels: value(.labels),
                reference: value(.reference), rating: value(.rating).flatMap(Int.init),
                difficulty: value(.difficulty).flatMap(Int.init)
            )
        }
        // Ask once, after validating every row and before submitting a single batch.
        for i in entries.indices where entries[i].end == nil && entries[i].hasMetadata {
            guard let pageMetadata else { throw IncompatibleMetadata() }
            switch pageMetadata {
            case .keep: entries[i].end = entries[i].start
            case .discard:
                entries[i] = BookmarkIndexEntry(title: entries[i].title, start: entries[i].start, end: nil)
            }
        }
        return entries
    }
}

/// Only direct, visible index files in Documents belong to this browser.
struct BookmarkIndexDirectory: Sendable {
    let directory: URL

    struct Group: Identifiable, Sendable {
        let id: String
        let files: [DiskFile]
    }

    private func checkDirectory() throws {
        var info = stat()
        guard directory.isFileURL, lstat(directory.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileReadUnknown)
        }
    }

    private func format(of url: URL) -> DelimitedText? {
        let name = url.lastPathComponent
        guard let format = DelimitedText(rawValue: url.pathExtension.lowercased()),
              !name.hasPrefix("."), !name.contains("\\"), !name.contains("\0"),
              url.absoluteURL == directory.appendingPathComponent(name, isDirectory: false).absoluteURL else { return nil }
        return format
    }

    func list() throws -> [Group] {
        try checkDirectory()
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                              options: .skipsHiddenFiles)
        // Enumeration can return another spelling of the sandbox path (/private/var vs /var).
        // Use only each direct child's name and retain the trusted Documents URL for all checks.
        let files = urls.compactMap { child -> DiskFile? in
            let url = directory.appendingPathComponent(child.lastPathComponent, isDirectory: false)
            guard format(of: url) != nil else { return nil }
            return try? DiskFile(url: url)
        }
        let grouped = Dictionary(grouping: files) { SortKey.sectionLetter($0.name, ignoreArticles: false) }
        return grouped.keys.sorted().map { key in
            let rows = grouped[key, default: []].sorted { lhs, rhs in
                if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
                let order = lhs.name.localizedStandardCompare(rhs.name)
                return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
            }
            return Group(id: key, files: rows)
        }
    }

    @discardableResult
    func validate(_ file: DiskFile) throws -> DelimitedText {
        try checkDirectory()
        guard let format = format(of: file.url), try DiskFile(url: file.url) == file else {
            throw CocoaError(.fileReadUnknown)
        }
        return format
    }

    func remove(_ file: DiskFile) throws {
        try validate(file)
        // Never recurse if a folder replaces a listed file.
        guard unlink(file.url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
