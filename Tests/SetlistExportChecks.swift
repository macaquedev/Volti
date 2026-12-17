import Foundation

// Only fields read by the snapshot. The host runner supplies LibraryModel.items(in:).
struct Score {
    let title, filename: String
    var parentFilename: String?
    var isBookmark: Bool { parentFilename != nil }
}
struct Setlist {
    let id: Int64?
    var title: String
    var isFolder = false
    var createdAt = Date()
}
struct SetlistItem {
    let id: Int64?
    let setlistID: Int64
    let scoreID: Int64?
    var placeholderTitle: String?
    let position: Int
}
@MainActor final class LibraryModel {
    var setlists: [Setlist]
    var setlistItems: [SetlistItem] {
        didSet { orderedItemsBySetlist.removeAll() }
    }
    var orderedItemsBySetlist: [Int64: [SetlistItem]] = [:]
    var scoresByID: [Int64: Score]

    init(setlists: [Setlist], setlistItems: [SetlistItem], scoresByID: [Int64: Score]) {
        self.setlists = setlists
        self.setlistItems = setlistItems
        self.scoresByID = scoresByID
    }
}

@main
struct SetlistExportChecks {
    @MainActor static func checkSnapshot(in folder: URL) throws {
        let list = Setlist(id: 1, title: "Suite / Reprise")
        let scores: [Int64: Score] = [7: Score(title: "Same", filename: "B.pdf"), 9: Score(title: "Same", filename: "A.pdf")]
        let library = LibraryModel(setlists: [list], setlistItems: [
            .init(id: 8, setlistID: 1, scoreID: 7, position: 4),
            .init(id: 2, setlistID: 2, scoreID: 7, position: 0),
            .init(id: 3, setlistID: 1, scoreID: nil, placeholderTitle: "Break", position: 2),
            .init(id: 6, setlistID: 1, scoreID: 9, position: 3),
            .init(id: 5, setlistID: 1, scoreID: 7, position: 1)
        ], scoresByID: scores)
        let snapshot = try SetlistExport(setlist: list, library: library)
        precondition(snapshot.entries.map(\.scoreID) == [7, nil, 9, 7])
        precondition(snapshot.entries.compactMap { $0.scoreID == nil ? nil : $0.filename } == ["B.pdf", "A.pdf", "B.pdf"])
        precondition(Set(snapshot.entries.map(\.identifier)).count == 4 && snapshot.scoreIDs == [7, 9])
        let text = snapshot.text(.init(alphabetical: true)) { $0 == 7 ? "B" : "A" }
        precondition(text == "\nSuite / Reprise\n\n1. “Break”\n2. “Same” by B\n3. “Same” by A\n4. “Same” by B\n")
        let archive = try snapshot.data(for: .includeScores,
                                        filesByID: [7: .init(pdf: Data("%PDF-B".utf8)), 9: .init(pdf: Data("%PDF-A".utf8))])
        try archive.write(to: folder.appendingPathComponent("ordered.4ss"))
        func rejects(_ modified: LibraryModel) throws {
            do {
                _ = try SetlistExport(setlist: list, library: modified)
                preconditionFailure("Stale or incomplete setlist was exported")
            } catch is PlistError {}
        }
        library.scoresByID[9] = nil
        try rejects(library)
        library.scoresByID = scores
        library.setlists[0].title = "Renamed"
        try rejects(library)
        library.setlists[0] = list
        library.setlists[0].createdAt.addTimeInterval(1)
        try rejects(library)
        library.setlists = []
        library.setlistItems = []
        try rejects(library)
        print("PASS: custom setlist order, repeated and equal titles, cue, missing score and stale share")
    }

    @MainActor static func checkBookmarks() throws {
        let list = Setlist(id: 1, title: "Suite")
        let parent = Score(title: "Parent", filename: "Suite.pdf")
        let item = Score(title: "Suite", filename: ".Bookmarks/1", parentFilename: parent.filename)
        let page = Score(title: "Suite", filename: ".Bookmarks/2", parentFilename: parent.filename)
        let rows = [2, 3, 1, 2].enumerated().map { index, id in
            SetlistItem(id: Int64(index), setlistID: 1, scoreID: Int64(id), position: index)
        }
        let library = LibraryModel(setlists: [list], setlistItems: rows, scoresByID: [1: parent, 2: item, 3: page])
        let snapshot = try SetlistExport(setlist: list, library: library)
        let names = snapshot.entries.map(\.filename)
        precondition(names[2] == parent.filename && names[0] == names[3] && names[0] == item.exportPDFFilename)
        precondition(names == ["Suite 2.pdf", "Suite 3.pdf", "Suite.pdf", "Suite 2.pdf"])
        let bytes: [Int64: Data] = [1: Data("%PDF-parent".utf8), 2: Data("%PDF-item".utf8), 3: Data("%PDF-page".utf8)]
        for format in [SetlistExport.Format.editable, .mostCompatible, .includeScores] {
            let share = try ForScoreShare.parse(snapshot.data(for: format, filesByID: bytes.mapValues { ForScoreFile(pdf: $0) }))
            precondition(share.entries.compactMap(\.filename) == names)
            if format == .includeScores {
                precondition(share.entries.map(\.pdfData) == [bytes[2], bytes[3], bytes[1], bytes[2]])
            }
        }
        let single = try ForScoreShare.parse(ForScoreFile(pdf: bytes[2]!).data(filename: item.exportPDFFilename, title: item.title))
        precondition(single.entries.first?.filename == names[0] && single.entries.first?.pdfData == bytes[2])
        print("PASS: standalone bookmark, repeated items and same-title page/parent across setlist formats")
    }

    @MainActor static func checkReservedNames() throws {
        let physical = Score(title: "Paper", filename: "STRASSE.pdf")
        let item = Score(title: "Straße", filename: ".Bookmarks/1", parentFilename: "J.pdf")
        let other = Score(title: "Straße", filename: ".Bookmarks/2", parentFilename: "J.pdf")
        for selection in [[physical, item, item], [item, item, physical]] {
            var batch = Score.ExportNames(reserving: selection)
            let names = selection.map { batch.reserve($0) }
            precondition(names.filter { $0 != physical.filename } == ["Straße 2.pdf", "Straße 3.pdf"])
            precondition(names.contains(physical.filename))
        }
        // A batch ignores unselected scores. A setlist reserves the whole
        // visible library and repeats a bookmark path only for the same ID.
        var onlyItem = Score.ExportNames(reserving: [item])
        precondition(onlyItem.reserve(item) == "Straße.pdf")
        let list = Setlist(id: 1, title: "Encore")
        let rows = [2, 3, 2].enumerated().map { index, id in
            SetlistItem(id: Int64(index), setlistID: 1, scoreID: Int64(id), position: index)
        }
        let library = LibraryModel(setlists: [list], setlistItems: rows, scoresByID: [1: physical, 2: item, 3: other])
        let archive = try SetlistExport(setlist: list, library: library)
        precondition(archive.entries.map(\.filename) == ["Straße 2.pdf", "Straße 3.pdf", "Straße 2.pdf"])

        // 249 bytes plus " 2.pdf". Shortening this stem to append " 2"
        // regenerates the parent name, so even standalone export must try 3.
        let stem = String(repeating: "曲", count: 83)
        let clipped = Score(title: stem + " 2", filename: ".Bookmarks/3", parentFilename: stem + " 2.pdf")
        precondition(clipped.exportPDFFilename == stem + " 3.pdf")
        var batch = Score.ExportNames(reserving: [clipped])
        let names = (3...12).map { _ in batch.reserve(clipped) }
        precondition(names.first == clipped.exportPDFFilename && names.last == String(stem.dropLast()) + " 12.pdf")
        precondition(Set(names).count == names.count && names.allSatisfy { $0.utf8.count <= 255 })
        print("PASS: case-folded reservations, unselected scores, repeated bookmarks and 255-byte suffix collisions")
    }

    @MainActor static func main() throws {
        try checkBookmarks()
        try checkReservedNames()
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try checkSnapshot(in: folder)
        let title = "Etude \"No. 1\" <𝄞> & C♯'s\nEncore"
        let score = SetlistExport.Entry(scoreID: 9, title: title, filename: "A & B.pdf", identifier: UUID())
        let repeatScore = SetlistExport.Entry(scoreID: 9, title: title, filename: score.filename, identifier: UUID())
        let pause = SetlistExport.Entry(scoreID: nil, title: "Cue & Pause", filename: UUID().uuidString, identifier: UUID())
        let export = SetlistExport(title: "A\t&\rB", entries: [score, pause, repeatScore])
        precondition(export.scoreIDs == [9])
        let example = SetlistExport(title: "Recital", entries: [score, pause, repeatScore])
        let numbered = example.text(ArchivePreferences()) { _ in "QA Composer" }
        precondition(numbered == "\nRecital\n\n1. “\(title)” by QA Composer\n2. “Cue & Pause”\n3. “\(title)” by QA Composer\n")
        let sorted = example.text(ArchivePreferences(numbers: false, composers: false, alphabetical: true)) { _ in "Ignored" }
        precondition(sorted == "\nRecital\n\nCue & Pause\n\(title)\n\(title)\n")
        let withoutName = example.text(ArchivePreferences()) { _ in nil }
        precondition(!withoutName.contains(" by ") && withoutName.hasSuffix("3. “\(title)”\n"))
        // A restriction applies to one submission. Saving defaults must preserve the
        // other choices, including an explicit opt-out from including extras.
        let draft = ArchivePreferences(extras: false, limitSharing: true)
        let defaults = [
            "share.score": draft.unrestricted,
            "share.include": ArchivePreferences(),
            "share.setlist": ArchivePreferences(editable: true),
            "share.text": ArchivePreferences(numbers: false, composers: false, alphabetical: true)
        ]
        let saved = try JSONEncoder().encode(defaults)
        let restored = try JSONDecoder().decode([String: ArchivePreferences].self, from: saved)
        precondition(draft.limitSharing && restored["share.score"] == ArchivePreferences(extras: false))
        precondition(restored["share.include"] == ArchivePreferences() && restored["share.setlist"]?.editable == true)
        precondition(example.text(restored["share.text"]!) { _ in "Ignored" } == sorted)
        print("PASS: saved archive choices, one-time restrictions and text list preferences")
        let pdf = Data("%PDF-1.7\n%fixture\n%%EOF".utf8)
        let single = try ForScoreFile(pdf: pdf).data(filename: score.filename, title: title)
        try single.write(to: folder.appendingPathComponent("score.4sc"))
        let fields = try BinaryPlist.parse(Gzip.decompress(single))
        precondition(fields.dict == ["pdfData": .data(pdf), "\(score.filename)|title": .string(title)])
        do {
            _ = try ForScoreFile(pdf: Data()).data(filename: score.filename, title: title)
            preconditionFailure("An empty PDF was exported as a score")
        } catch is PlistError {}
        let metadata = ForScoreMetadata(composer: "A, B", genres: "Classical", tags: "Solo",
                                        labels: "Blue", reference: "Edition", rating: 2, difficulty: 3,
                                        tempo: 88, musicalKey: "B♭ minor", durationSeconds: 83)
        let extra = try ForScoreFile(pdf: pdf, metadata: metadata).data(filename: score.filename, title: title)
        try extra.write(to: folder.appendingPathComponent("extras.4sc"))
        let included = try export.data(for: .includeScores, filesByID: [9: .init(pdf: pdf, metadata: metadata)])
        try included.write(to: folder.appendingPathComponent("extras.4ss"))
        let parsed = try BinaryPlist.parse(Gzip.decompress(extra)).dict!
        let decoded = try ForScoreMetadata(share: parsed, filename: score.filename)
        precondition(metadata == decoded)
        for (key, code, total) in [("C major", 110, 5), ("D♯ major", 220, 5025), ("B♭ minor", 701, 83)] {
            let sample = ForScoreMetadata(musicalKey: key, durationSeconds: total)
            let compressed = try ForScoreFile(pdf: pdf, metadata: sample).data(filename: "A|B.pdf", title: title)
            let record = try BinaryPlist.parse(Gzip.decompress(compressed)).dict!
            precondition(record["A|B.pdf|key"] == .int(Int64(code)))
            precondition(record["A|B.pdf|minutes"] == (total < 60 ? nil : .int(Int64(total / 60))))
            precondition(record["A|B.pdf|seconds"] == .int(Int64(total % 60)))
            let recovered = try ForScoreMetadata(share: record, filename: "A|B.pdf")
            precondition(recovered == sample)
        }
        // Exercise the compact strings that the on-device key wheels actually persist.
        for note in 1...7 {
            for accidental in 0...2 {
                for mode in 0...1 {
                    let code = note * 100 + accidental * 10 + mode
                    let key = MusicalKey(archiveCode: code)!
                    let fields = try ForScoreMetadata(musicalKey: key.text).fields(filename: "A.pdf")
                    precondition(fields["A.pdf|key"] as? Int == code)
                    precondition(MusicalKey(key.longName) == key)
                }
            }
        }
        precondition(MusicalKey("D♯")?.archiveCode == 220 && MusicalKey("Bb minor")?.archiveCode == 701)
        precondition(MusicalKey(archiveCode: Int.min) == nil && MusicalKey(archiveCode: Int.max) == nil)
        let invalid: [String: PlistValue] = [
            "A.pdf|rating": .int(6), "A.pdf|difficulty": .int(4), "A.pdf|key": .int(702),
            "A.pdf|bpm": .bool(true), "A.pdf|seconds": .int(60), "A.pdf|minutes": .int(.max),
            "A.pdf|genre": .array([.string("genre")]), "A.pdf|labels": .data(Data()),
            "A.pdf|duration": .int(1), "other.pdf|composer": .string("foreign")
        ]
        for (field, value) in invalid {
            do {
                _ = try ForScoreMetadata(share: [field: value], filename: "A.pdf")
                preconditionFailure("Invalid metadata accepted")
            } catch is PlistError {}
        }
        do {
            _ = try ForScoreFile(pdf: pdf, metadata: .init(rating: 6)).data(filename: score.filename, title: title)
            preconditionFailure("Invalid metadata exported")
        } catch is PlistError {}
        if CommandLine.arguments.count == 4 {
            let source = try Data(contentsOf: folder.appendingPathComponent("reference.pdf"))
            let rebuilt = try ForScoreFile(pdf: source).data(filename: CommandLine.arguments[2], title: CommandLine.arguments[3])
            try rebuilt.write(to: folder.appendingPathComponent("rebuilt.4sc"))
        }
        for (format, name) in [(SetlistExport.Format.editable, "editable"), (.mostCompatible, "most"), (.includeScores, "include")] {
            let encoded = try export.data(for: format, filesByID: [9: .init(pdf: pdf)])
            try encoded.write(to: folder.appendingPathComponent(name))
            if format != .editable {
                let plist = try BinaryPlist.parse(Gzip.decompress(encoded))
                precondition(plist.dict?["$archiver"]?.string == "NSKeyedArchiver")
            }
        }
        do {
            _ = try export.data(for: .includeScores)
            preconditionFailure("A missing PDF was silently replaced")
        } catch is PlistError {}
        do {
            _ = try SetlistExport(title: "invalid\u{0}", entries: []).data(for: .editable)
            preconditionFailure("Invalid XML control character accepted")
        } catch is PlistError {}
        let large = Data((0..<180000).map { _ in UInt8.random(in: 0...255) })
        let roundTrip = try Gzip.decompress(Gzip.compress(large))
        precondition(roundTrip == large)
    }
}
