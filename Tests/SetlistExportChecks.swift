import Foundation

@main
struct SetlistExportChecks {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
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
        precondition(ArchivePreferences(limitSharing: true).unrestricted == ArchivePreferences())
        let pdf = Data("%PDF-1.7\n%fixture\n%%EOF".utf8)
        let single = try ForScoreFile.data(filename: score.filename, title: title, pdfData: pdf)
        try single.write(to: folder.appendingPathComponent("score.4sc"))
        let fields = try BinaryPlist.parse(Gzip.decompress(single))
        precondition(fields.dict == ["pdfData": .data(pdf), "\(score.filename)|title": .string(title)])
        do {
            _ = try ForScoreFile.data(filename: score.filename, title: title, pdfData: Data())
            preconditionFailure("An empty PDF was exported as a score")
        } catch is PlistError {}
        let metadata = ForScoreMetadata(composer: "A, B", genres: "Classical", tags: "Solo",
                                        labels: "Blue", reference: "Edition", rating: 2, difficulty: 3,
                                        tempo: 88, musicalKey: "B♭ minor", durationSeconds: 83)
        let extra = try ForScoreFile.data(filename: score.filename, title: title, pdfData: pdf, metadata: metadata)
        try extra.write(to: folder.appendingPathComponent("extras.4sc"))
        let included = try export.data(for: .includeScores, pdfDataByID: [9: pdf], metadataByID: [9: metadata])
        try included.write(to: folder.appendingPathComponent("extras.4ss"))
        let parsed = try BinaryPlist.parse(Gzip.decompress(extra)).dict!
        let decoded = try ForScoreMetadata(share: parsed, filename: score.filename)
        precondition(metadata == decoded)
        for (key, code, total) in [("C major", 110, 5), ("D♯ major", 220, 5025), ("B♭ minor", 701, 83)] {
            let sample = ForScoreMetadata(musicalKey: key, durationSeconds: total)
            let compressed = try ForScoreFile.data(filename: "A|B.pdf", title: title, pdfData: pdf, metadata: sample)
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
            _ = try ForScoreFile.data(filename: score.filename, title: title, pdfData: pdf, metadata: .init(rating: 6))
            preconditionFailure("Invalid metadata exported")
        } catch is PlistError {}
        if CommandLine.arguments.count == 4 {
            let source = try Data(contentsOf: folder.appendingPathComponent("reference.pdf"))
            let rebuilt = try ForScoreFile.data(filename: CommandLine.arguments[2], title: CommandLine.arguments[3], pdfData: source)
            try rebuilt.write(to: folder.appendingPathComponent("rebuilt.4sc"))
        }
        for (format, name) in [(SetlistExport.Format.editable, "editable"), (.mostCompatible, "most"), (.includeScores, "include")] {
            let encoded = try export.data(for: format, pdfDataByID: [9: pdf])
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
