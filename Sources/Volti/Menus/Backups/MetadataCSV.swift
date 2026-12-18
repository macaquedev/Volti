import Foundation

/// Spreadsheet round-trip of score metadata, matched on PDF filename when importing.
enum MetadataCSV {
    static let columns = ["Filename", "Title", "Composers", "Genres", "Tags", "Labels", "Reference",
                          "Rating", "Difficulty", "Duration", "Tempo", "Key"]

    enum Encoding: String, CaseIterable {
        case utf8 = "UTF-8", utf16 = "UTF-16"
    }

    enum Separator: String, CaseIterable {
        case comma = "Comma", semicolon = "Semicolon", tab = "Tab"

        var scalar: Unicode.Scalar {
            switch self {
            case .comma: ","
            case .semicolon: ";"
            case .tab: "\t"
            }
        }
    }

    static let forScoreColumns = [
        "Filename", "Title", "Start Page (Bookmark)", "End Page (Bookmark)", "Composers", "Genres",
        "Tags", "Labels", "Reference", "Rating", "Difficulty", "Minutes", "Seconds", "keysf", "keymi"
    ]

    // Signed fifths, from seven flats to seven sharps, for major and minor.
    private static let signatures = [
        ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"],
        ["A♭m", "E♭m", "B♭m", "Fm", "Cm", "Gm", "Dm", "Am", "Em", "Bm", "F♯m", "C♯m", "G♯m", "D♯m", "A♯m"]
    ]

    private static func signature(_ raw: String?) -> (sf: String, mi: String, unsupported: Bool) {
        guard let raw, !raw.isEmpty, raw != "-" else { return ("", "", false) }
        let key = MusicalKey(raw)?.text
        if key == "D♯" { return ("-10", "0", true) }
        if let key {
            for (mode, names) in signatures.enumerated() {
                if let index = names.firstIndex(of: key) { return (String(index - 7), String(mode), false) }
            }
        }
        return ("", "", true)
    }

    private static func bounds(_ item: Score, in parent: Score) -> ClosedRange<Int>? {
        guard let start = item.bookmarkStart, let end = item.bookmarkEnd,
              PageBookmark.isValidRange(start: start, end: end, pageCount: parent.pageCount) else { return nil }
        return (start + 1)...(end + 1)
    }

    private static func exportRows(_ scores: [Score]) -> [(Score, String, ClosedRange<Int>?)] {
        let items = Dictionary(grouping: scores.filter(\.isItemBookmark), by: \.parentScoreID)
        var result: [(Score, String, ClosedRange<Int>?)] = []
        for parent in scores where !parent.isBookmark {
            result.append((parent, parent.filename, nil))
            guard let id = parent.id else { continue }
            for item in items[id] ?? [] {
                if let pages = bounds(item, in: parent) { result.append((item, parent.filename, pages)) }
            }
        }
        return result
    }

    /// The fields sent to the share sheet and the warning describe the same export.
    /// The identities keep an open confirmation from switching libraries or generations.
    struct Export: Equatable {
        struct Source: Equatable {
            let id: Int64?
            let addedAt: Date
            let sha256: String
        }

        let activeID: Int64?
        let sources: [Source]
        let separator: Separator
        let data: Data
        let warning: String?
    }

    private static func exportWarning(omitted: Int, keys: Int) -> String? {
        var warnings: [String] = []
        if omitted > 0 {
            let subject = omitted == 1 ? "1 bookmark needs" : "\(omitted) bookmarks need"
            warnings.append("\(subject) a score and valid page range in this library to be exported.")
        }
        if keys > 0 {
            let subject = keys == 1 ? "1 key signature" : "\(keys) key signatures"
            warnings.append("forScore cannot restore \(subject) from this file.")
        }
        return warnings.isEmpty ? nil : warnings.joined(separator: "\n")
    }

    static func prepareExport(_ scores: [Score], activeID: Int64?, encoding: Encoding,
                              separator: Separator) throws -> Export {
        var rows = [forScoreColumns]
        var sources: [Export.Source] = []
        var omitted = scores.lazy.filter(\.isItemBookmark).count
        var unsupported = 0
        for (score, name, bounds) in exportRows(scores) {
            sources.append(.init(id: score.id, addedAt: score.addedAt, sha256: score.sha256))
            if bounds != nil { omitted -= 1 }
            let key = signature(score.musicalKey)
            if key.unsupported { unsupported += 1 }
            let duration = score.durationSeconds
            let metadata = [score.composer, score.genres, score.tags, score.labels, score.reference].map { $0 ?? "" }
            var row = [name, score.title, bounds.map { String($0.lowerBound) } ?? "",
                       bounds.map { String($0.upperBound) } ?? ""]
            row += metadata
            row += [String(score.rating), String(score.difficulty),
                    duration.map { String($0 / 60) } ?? "", duration.map { String($0 % 60) } ?? "",
                    key.sf, key.mi]
            rows.append(row)
        }
        let text = encode(rows, separator: separator.scalar, newline: "\n")
        let data: Data
        switch encoding {
        case .utf8: data = Data(text.utf8)
        case .utf16:
            guard let bytes = text.data(using: .utf16LittleEndian) else { throw PlanError.invalidEncoding }
            data = Data([0xff, 0xfe]) + bytes
        }
        return Export(activeID: activeID, sources: sources, separator: separator, data: data,
                      warning: exportWarning(omitted: omitted, keys: unsupported))
    }

    private static func encode(_ rows: [[String]], separator: Unicode.Scalar, newline: String) -> String {
        rows.map { row in
            row.map { escape($0, separator: separator) }.joined(separator: String(separator))
        }.joined(separator: newline) + newline
    }

    struct Plan {
        var edits: [Score] = []
        var matchedCount = 0
        var duplicateCount = 0
        var unmatchedCount = 0
        var matchedParentIDs: Set<Int64> = []
        var isForScore = false
        var additions: [Score] = []
        var removals: [Score] = []
        var omittedItemCount = 0
        var unmatchedItemCount = 0
        var ambiguousItemCount = 0
        var unsupportedKeyCount = 0
        var incompleteCount = 0

        var unsupportedCount: Int {
            omittedItemCount + unmatchedItemCount + ambiguousItemCount + unsupportedKeyCount + incompleteCount
        }

        var warning: String? {
            guard unsupportedCount > 0 else { return nil }
            var notices: [String] = []
            func note(_ action: String, _ count: Int, _ noun: String) {
                guard count > 0 else { return }
                notices.append("\(action) \(count) \(noun)\(count == 1 ? "" : "s").")
            }
            note("Kept", omittedItemCount, "omitted bookmark")
            note("Skipped", unmatchedItemCount, "unmatched bookmark")
            note("Skipped", ambiguousItemCount, "ambiguous bookmark")
            note("Skipped", unsupportedKeyCount, "unsupported key signature")
            note("Skipped", incompleteCount, "incomplete record")
            return notices.joined(separator: " ")
        }
    }

    enum PlanError: LocalizedError, Equatable {
        case unsupportedHeader
        case unsupportedLegacyColumn
        case invalidNumber(column: String, record: Int)
        case invalidEncoding
        case ambiguousHeader
        case invalidCSV
        case missingFilename
        case ambiguousFilename(String)
        case conflict(filename: String, firstRecord: Int, secondRecord: Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedHeader: "Include each of the 15 forScore columns exactly once."
            case .unsupportedLegacyColumn: "The CSV header contains an empty or unsupported column."
            case let .invalidNumber(column, record): "Invalid \(column) in CSV record \(record). No scores updated."
            case .invalidEncoding: "Use UTF-8 or UTF-16 with a byte order mark."
            case .ambiguousHeader: "Use unique column names, one Filename column and a consistent separator."
            case .invalidCSV: "The CSV file is empty or malformed."
            case .missingFilename: "The CSV file needs a Filename column."
            case .ambiguousFilename(let name): "More than one score matches \(name). No scores updated."
            case let .conflict(name, first, second):
                "Conflicting records \(first) and \(second) for \(name). No scores updated."
            }
        }
    }

    /// Compatibility for callers expecting every match, including unchanged scores.
    static func apply(_ text: String, to scores: [Score]) -> [Score] {
        (try? plan(text, to: scores, includeUnchanged: true).edits) ?? []
    }

    static func plan(_ text: String, to scores: [Score]) throws -> Plan {
        try plan(text, to: scores, includeUnchanged: false)
    }

    static func plan(_ data: Data, to scores: [Score]) throws -> Plan {
        let text: String
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            let encoding: String.Encoding = data.first == 0xff ? .utf16LittleEndian : .utf16BigEndian
            guard data.count.isMultiple(of: 2),
                  let decoded = String(data: data.dropFirst(2), encoding: encoding) else {
                throw PlanError.invalidEncoding
            }
            text = decoded
        } else {
            guard let decoded = String(data: data, encoding: .utf8) else { throw PlanError.invalidEncoding }
            text = decoded
        }
        guard !text.utf8.contains(0) else { throw PlanError.invalidEncoding }

        // Only the header chooses the delimiter. A quoted data cell must never
        // disqualify a second possible reading of an ambiguous header.
        var separator: Unicode.Scalar?
        var foundHeader = false
        for candidate in Separator.allCases {
            guard let header = DelimitedText.parse(text, separator: candidate.scalar, headerOnly: true).first else {
                continue
            }
            foundHeader = true
            for field in header where field.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "filename" {
                guard separator == nil else { throw PlanError.ambiguousHeader }
                separator = candidate.scalar
            }
        }
        guard foundHeader else { throw PlanError.invalidCSV }
        guard let separator else { throw PlanError.missingFilename }
        return try plan(text, to: scores, includeUnchanged: false, separator: separator)
    }

    private static func plan(_ text: String, to scores: [Score], includeUnchanged: Bool,
                             separator: Unicode.Scalar = ",") throws -> Plan {
        guard let header = DelimitedText.parse(text, separator: separator, headerOnly: true).first else {
            throw PlanError.invalidCSV
        }
        let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let expected = forScoreColumns.map { $0.lowercased() }
        let isForScore = names.count == expected.count && Set(names) == Set(expected)
        let table = DelimitedText.parse(text, separator: separator, preserveEmptyRecords: isForScore)
        guard table.first == header else { throw PlanError.invalidCSV }
        if isForScore {
            let positions = expected.compactMap { names.firstIndex(of: $0) }
            return try forScorePlan(table.dropFirst(), positions: positions, scores: scores,
                                    includeUnchanged: includeUnchanged, terminated: text.utf8.last == 10)
        }
        let distinctive = Set(expected).subtracting(columns.map { $0.lowercased() })
        guard distinctive.isDisjoint(with: names) else { throw PlanError.unsupportedHeader }
        guard Set(names).count == names.count else { throw PlanError.ambiguousHeader }
        let index = Dictionary(uniqueKeysWithValues: zip(names, names.indices))
        guard let filenameColumn = index["filename"] else { throw PlanError.missingFilename }
        let supported = Set(columns.map { $0.lowercased() })
        guard supported.isSuperset(of: names) else { throw PlanError.unsupportedLegacyColumn }
        let byName = Dictionary(grouping: scores.lazy.filter { !$0.isBookmark }) { $0.filename.lowercased() }
        enum Target: Hashable { case stored(Int64), unsaved(String) }
        var firstRecord: [Target: Int] = [:]
        var matchedParentIDs: Set<Int64> = []
        var edits: [Score] = []
        var duplicates = 0
        var unmatched = 0
        for offset in table.indices.dropFirst() {
            let row = table[offset]
            // A shortened header must not turn a forScore Item into a parent edit.
            guard row.count <= header.count else { throw PlanError.invalidCSV }
            guard filenameColumn < row.count, let matches = byName[row[filenameColumn].lowercased()] else {
                unmatched += 1
                continue
            }
            guard matches.count == 1 else { throw PlanError.ambiguousFilename(row[filenameColumn]) }
            let original = matches[0]
            let target = original.id.map(Target.stored) ?? .unsaved(original.filename)
            // Count logical records including the header. Even an unchanged first row
            // must participate, and an omitted trailing cell differs from an empty one.
            if let first = firstRecord[target] {
                guard row.elementsEqual(table[first], by: { $0.utf8.elementsEqual($1.utf8) }) else {
                    throw PlanError.conflict(filename: original.filename, firstRecord: first + 1, secondRecord: offset + 1)
                }
                duplicates += 1
                continue
            }
            firstRecord[target] = offset
            if let id = original.id { matchedParentIDs.insert(id) }
            var score = original
            func value(_ column: String) -> String? {
                guard let position = index[column.lowercased()], position < row.count else { return nil }
                return row[position].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let title = value("Title")?.nilIfEmpty { score.title = title }
            if let composers = value("Composers") { score.composer = composers.nilIfEmpty }
            if let genres = value("Genres") { score.genres = genres.nilIfEmpty }
            if let tags = value("Tags") { score.tags = tags.nilIfEmpty }
            if let labels = value("Labels") { score.labels = labels.nilIfEmpty }
            if let reference = value("Reference") { score.reference = reference.nilIfEmpty }
            // Omitted cells preserve the original. Only explicit blanks and valid
            // zero durations clear values. Reject malformed numbers before saving.
            func number(_ column: String, in range: ClosedRange<Int>) throws -> Int? {
                guard let text = value(column) else { return nil }
                if text.isEmpty { return 0 }
                guard let parsed = Int(text), range.contains(parsed) else {
                    throw PlanError.invalidNumber(column: column, record: offset + 1)
                }
                return parsed
            }
            if let rating = try number("Rating", in: 0...5) { score.rating = rating }
            if let difficulty = try number("Difficulty", in: 0...3) { score.difficulty = difficulty }
            if let text = value("Duration") {
                guard let duration = MetadataValues.parseDuration(text.isEmpty ? "0" : text, allowingZero: true) else {
                    throw PlanError.invalidNumber(column: "Duration", record: offset + 1)
                }
                score.durationSeconds = duration == 0 ? nil : duration
            }
            if let tempo = try number("Tempo", in: 1...Int.max) { score.tempo = tempo == 0 ? nil : tempo }
            if let key = value("Key") { score.musicalKey = key.nilIfEmpty }
            if includeUnchanged || score != original { edits.append(score) }
        }
        return Plan(edits: edits, matchedCount: firstRecord.count, duplicateCount: duplicates,
                    unmatchedCount: unmatched, matchedParentIDs: matchedParentIDs)
    }

    private static func forScorePlan(_ rows: ArraySlice<[String]>, positions: [Int], scores: [Score],
                                     includeUnchanged: Bool, terminated: Bool) throws -> Plan {
        var plan = Plan(isForScore: true)
        var omitted: [Score] = []
        let ids = Dictionary(grouping: scores.compactMap(\.id), by: { $0 })
        let bookmarkIDs = Dictionary(grouping: scores.compactMap(\.bookmarkID), by: { $0 })
        let parents = Dictionary(grouping: scores.filter { !$0.isBookmark }) { $0.filename.lowercased() }
        let items = Dictionary(grouping: scores.filter(\.isItemBookmark), by: \.parentScoreID)
        var physical: [String: [String]] = [:]
        var order: [String] = []
        var children: [String: [[String]]] = [:]
        for fields in rows {
            guard fields.count == positions.count, !fields[positions[0]].isEmpty else {
                plan.incompleteCount += 1
                continue
            }
            let row = positions.map { fields[$0] }
            let name = row[0].lowercased()
            if !row[2].isEmpty || !row[3].isEmpty {
                children[name, default: []].append(row)
            } else if physical.updateValue(row, forKey: name) == nil {
                order.append(name)
            } else {
                plan.duplicateCount += 1
            }
        }

        // Resolve the last complete parent record against the original snapshot.
        // An unchanged parent is still required before considering its Item rows.
        for name in order {
            guard let matches = parents[name] else { plan.unmatchedCount += 1; continue }
            guard matches.count == 1 else { throw PlanError.ambiguousFilename(name) }
            let parent = matches[0]
            guard let id = parent.id, ids[id]?.count == 1 else {
                plan.incompleteCount += 1
                continue
            }
            guard let row = physical[name], let edit = updated(parent, row: row, plan: &plan) else { continue }
            plan.matchedCount += 1
            if includeUnchanged || edit != parent { plan.edits.append(edit) }
            plan.matchedParentIDs.insert(id)
            let supplied = children.removeValue(forKey: name) ?? []
            let existing = items[id] ?? []
            let byTitle = Dictionary(grouping: existing) { Array($0.title.utf8) }
            let incoming = Dictionary(grouping: supplied) { Array($0[1].utf8) }
            for item in existing where incoming[Array(item.title.utf8)] == nil {
                let key = Array(item.title.utf8)
                guard byTitle[key]?.count == 1,
                      let itemID = item.id, ids[itemID]?.count == 1,
                      let bookmarkID = item.bookmarkID, bookmarkIDs[bookmarkID]?.count == 1,
                      !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      bounds(item, in: parent) != nil else {
                    plan.ambiguousItemCount += 1
                    plan.omittedItemCount += 1
                    continue
                }
                omitted.append(item)
            }
            for child in supplied {
                let key = Array(child[1].utf8)
                let matches = byTitle[key] ?? []
                guard matches.count <= 1, incoming[key]?.count == 1 else {
                    plan.ambiguousItemCount += 1
                    continue
                }
                guard !child[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let start = Int(child[2]), let end = Int(child[3]),
                      start > 0, end >= start, end <= parent.pageCount else {
                    plan.incompleteCount += 1
                    continue
                }
                var source = matches.first ?? parent
                if matches.isEmpty {
                    source.id = nil
                    source.bookmarkID = nil
                    source.parentScoreID = id
                    source.parentFilename = parent.filename
                    source.tempo = nil
                    source.musicalKey = nil
                } else {
                    guard let itemID = source.id, ids[itemID]?.count == 1,
                          let bookmarkID = source.bookmarkID, bookmarkIDs[bookmarkID]?.count == 1 else {
                        plan.ambiguousItemCount += 1
                        continue
                    }
                }
                guard var proposed = updated(source, row: child, plan: &plan) else { continue }
                proposed.bookmarkStart = start - 1
                proposed.bookmarkEnd = end - 1
                if matches.isEmpty {
                    plan.additions.append(proposed)
                } else {
                    plan.matchedCount += 1
                    if includeUnchanged || proposed != source { plan.edits.append(proposed) }
                }
            }
        }
        for orphaned in children.values { plan.unmatchedItemCount += orphaned.count }
        plan.unmatchedCount += plan.unmatchedItemCount
        // A file cut just after the final field still parses as a complete row.
        // Only a clean, terminated file may preview removals from matched parents.
        if terminated && plan.duplicateCount == 0 && plan.unmatchedCount == 0 && plan.unsupportedCount == 0 {
            plan.removals = omitted
        } else {
            plan.omittedItemCount += omitted.count
        }
        return plan
    }

    private static func updated(_ original: Score, row: [String], plan: inout Plan) -> Score? {
        var score = original
        if !row[1].isEmpty { score.title = row[1] }
        score.composer = row[4].nilIfEmpty
        score.genres = row[5].nilIfEmpty
        score.tags = row[6].nilIfEmpty
        score.labels = row[7].nilIfEmpty
        score.reference = row[8].nilIfEmpty
        guard let rating = Int(row[9].isEmpty ? "0" : row[9]), (0...5).contains(rating),
              let difficulty = Int(row[10].isEmpty ? "0" : row[10]), (0...3).contains(difficulty),
              (row[13].isEmpty && row[14].isEmpty) || (Int(row[13]) != nil && Int(row[14]) != nil) else {
            plan.incompleteCount += 1
            return nil
        }
        score.rating = rating
        score.difficulty = difficulty
        if row[11].isEmpty && row[12].isEmpty {
            score.durationSeconds = nil
        } else {
            guard let minutes = Int(row[11].isEmpty ? "0" : row[11]),
                  let seconds = Int(row[12].isEmpty ? "0" : row[12]),
                  (0...59).contains(seconds), minutes >= 0, minutes <= (Int(Int32.max) - seconds) / 60 else {
                plan.incompleteCount += 1
                return nil
            }
            score.durationSeconds = minutes * 60 + seconds
        }
        let current = signature(original.musicalKey)
        if row[13] == current.sf && row[14] == current.mi {
            // Preserve the original spelling even when forScore cannot import it.
            if current.unsupported { plan.unsupportedKeyCount += 1 }
        } else if row[13].isEmpty && row[14].isEmpty {
            score.musicalKey = nil
        } else if let sf = Int(row[13]), (-7...7).contains(sf),
                  let mi = Int(row[14]), signatures.indices.contains(mi) {
            score.musicalKey = signatures[mi][sf + 7]
        } else {
            score.musicalKey = nil
            plan.unsupportedKeyCount += 1
        }
        return score
    }

    private static func escape(_ field: String, separator: Unicode.Scalar) -> String {
        // CSV punctuation is defined by scalar, even when Swift groups CRLF
        // or punctuation followed by a combining mark into one Character.
        guard field.unicodeScalars.contains(where: { $0 == separator || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\""
    }
}
