import Foundation

@main
enum ShareImportChecks {
    static func main() throws {
        try gzipMembers()
        let filename = "No. 1 & 2.pdf"
        let title = "Etude \"α\" & C♯ 𝄞"
        let pdf = Data("%PDF-1.7\n%fixture\n%%EOF".utf8)
        let single = try ForScoreFile.data(filename: filename, title: title, pdfData: pdf)
        let score = try ForScoreShare.parse(single)
        precondition(score.format == .score && score.title == title)
        precondition(score.entries == [.init(title: title, filename: filename, identifier: nil, pdfData: pdf, metadata: nil)])

        func item() -> SetlistExport.Entry {
            .init(scoreID: 9, title: title, filename: filename, identifier: UUID())
        }
        let pause = SetlistExport.Entry(scoreID: nil, title: "Cue & Pause", filename: UUID().uuidString, identifier: UUID())
        let export = SetlistExport(title: "A & B", entries: [item(), pause, item()])
        let included = try export.data(for: .includeScores, pdfDataByID: [9: pdf])
        let editable = try export.data(for: .editable)
        let xml = String(decoding: editable, as: UTF8.self)
        let plain = try ForScoreShare.parse(editable)
        let literal = try ForScoreShare.parse(Data(xml.replacingOccurrences(of: "&amp; ", with: "& ").utf8))
        precondition(plain == literal && plain.format == .editable && plain.title == export.title)
        let most = try ForScoreShare.parse(export.data(for: .mostCompatible))
        let full = try ForScoreShare.parse(included)
        precondition(most.format == .mostCompatible && full.format == .includeScores)
        for share in [plain, most, full] {
            precondition(share.entries.map(\.title) == [title, pause.title, title])
            precondition(share.entries.map(\.filename) == [filename, nil, filename])
            let payload = share.format == .includeScores ? pdf : nil
            precondition(share.entries.map(\.pdfData) == [payload, nil, payload])
            let ids = share.entries.compactMap(\.identifier)
            precondition(ids == (share.format == .editable ? [] : export.entries.map(\.identifier)))
        }
        let metadata = ForScoreMetadata(composer: "Mozart, Bach", genres: "Study", tags: "Piano", labels: "Blue",
                                        reference: "α", rating: 2, difficulty: 3, tempo: 88,
                                        musicalKey: "B♭ minor", durationSeconds: 83)
        let enriched = try ForScoreFile.data(filename: filename, title: title, pdfData: pdf, metadata: metadata)
        let enrichedScore = try ForScoreShare.parse(enriched)
        precondition(enrichedScore.entries == [.init(title: title, filename: filename, identifier: nil,
                                                    pdfData: pdf, metadata: metadata)])
        let other = SetlistExport.Entry(scoreID: 10, title: "Other", filename: "A|B.pdf", identifier: UUID())
        let second = ForScoreMetadata(musicalKey: "D♯ major", durationSeconds: 5025)
        let mixed = SetlistExport(title: "Mix", entries: [item(), pause, other, item()])
        let archive = try mixed.data(for: .includeScores, pdfDataByID: [9: pdf, 10: pdf],
                                     metadataByID: [9: metadata, 10: second])
        let restored = try ForScoreShare.parse(archive)
        precondition(restored.entries.map(\.metadata) == [metadata, nil, second, metadata])
        precondition(restored.entries.map(\.pdfData) == [pdf, nil, pdf, pdf])
        precondition(restored.entries.map(\.identifier) == mixed.entries.map(\.identifier))
        for list in [plain, most, full] { precondition(list.entries.allSatisfy { $0.metadata == nil }) }

        // The binary plist chooses a different storage width for mixed non-ASCII
        // text. Both envelopes must preserve the full logical metadata allowance.
        let limit = ForScoreMetadata.maxTextBytes
        let boundary = ForScoreMetadata(reference: "é" + String(repeating: "x", count: limit - 2))
        let longScore = try ForScoreShare.parse(ForScoreFile.data(
            filename: filename, title: title, pdfData: pdf, metadata: boundary))
        let longList = try ForScoreShare.parse(export.data(
            for: .includeScores, pdfDataByID: [9: pdf], metadataByID: [9: boundary]))
        precondition(longScore.entries.first?.metadata == boundary)
        precondition(longList.entries.map(\.metadata) == [boundary, nil, boundary])
        // Multibyte characters can also occupy fewer UTF-16 bytes than UTF-8.
        let overLimit = String(repeating: "語", count: limit / 3 + 1)
        let longPlist = try PropertyListSerialization.data(fromPropertyList: [overLimit], format: .binary, options: 0)
        try rejects { try BinaryPlist.parse(longPlist, maxStringBytes: limit) }
        print("PASS: mixed Unicode metadata at the UTF-8 byte limit, over-limit string rejected")

        for (key, value) in [("Other.pdf|composer", "Wrong"), (filename + "|key", "C major"),
                             (filename + "|ignored", "Unknown")] {
            var fields = try ForScoreFile.fields(filename: filename, title: title, pdfData: pdf)
            fields[key] = value
            let plist = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            try rejects { try ForScoreShare.parse(Gzip.compress(plist)) }
        }
        var mismatched = try Gzip.decompress(archive)
        guard let range = mismatched.range(of: Data("A|B.pdf|key".utf8)) else { preconditionFailure("Missing key") }
        mismatched.replaceSubrange(range, with: "B|A.pdf|key".utf8)
        try rejects { try ForScoreShare.parse(Gzip.compress(mismatched)) }
        let path = pause.filename
        let rows = [["Title": pause.title, "FilePath": path, "Identifier": UUID().uuidString, "Placeholder": 1]] as NSArray
        let files = [[path + "|title": pause.title, path + "|rating": 3, "pdfData": Data()]] as NSArray
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.encode(rows, forKey: "setlist")
        archiver.encode(files, forKey: "files")
        archiver.finishEncoding()
        try rejects { try ForScoreShare.parse(Gzip.compress(archiver.encodedData)) }
        print("PASS: metadata round trips, repeats, independent same-PDF records, rejected foreign fields and placeholder extras")
        for invalid in ["../X.pdf", "/X.pdf", "X\\Y.pdf", "file:X.pdf", "X.txt"] {
            try rejects { try ForScoreShare.parse(ForScoreFile.data(filename: invalid, title: title, pdfData: pdf)) }
        }
        let badXML = [
            xml.replacingOccurrences(of: "score title", with: "unknown title"),
            xml.replacingOccurrences(of: "path=", with: "other="),
            xml.replacingOccurrences(of: "<forScore", with: "<!DOCTYPE forScore [<!ENTITY x 'x'>]><forScore"),
            xml.replacingOccurrences(of: "</forScore>", with: ""),
            xml.replacingOccurrences(of: "Cue", with: "&unknown;")
        ]
        for text in badXML { try rejects { try ForScoreShare.parse(Data(text.utf8)) } }
        try rejects { try ForScoreShare.parse(ForScoreFile.data(filename: filename, title: title, pdfData: Data([0]))) }
        try rejects { try ForScoreShare.parse(included.dropLast()) }
        var damaged = single
        damaged[damaged.count - 8] ^= 1
        try rejects { try ForScoreShare.parse(damaged) }
        var oversized = single
        oversized[oversized.count - 1] = 5 // ISIZE over 64 MiB, rejected before allocation.
        try rejects { try ForScoreShare.parse(oversized) }
        let raw = try Gzip.decompress(included)
        try rejects { try BinaryPlist.parse(raw, maxObjects: 2) }
        let plist = try BinaryPlist.parse(raw)
        try rejects { try KeyedArchive(plist, key: "setlist", maxValues: 5) }
        try rejects { try BinaryPlist.parse(raw, maxStringBytes: 3) }
        let cycle: PlistValue = .dict(["$objects": .array([.uid(0)]), "$top": .dict(["root": .uid(0)])])
        try rejects { try KeyedArchive(cycle) }
        let layers = ["layers": [["name": "Ink", "number": 1]]] as NSDictionary
        let layerData = try NSKeyedArchiver.archivedData(withRootObject: layers, requiringSecureCoding: true)
        let decoded = try ForScoreBackup.layers(inArchive: layerData)
        precondition(decoded.map(\.name) == ["Ink"])
        let duplicate = SetlistExport(title: "Repeated ID", entries: [pause, pause])
        try rejects { try ForScoreShare.parse(duplicate.data(for: .mostCompatible)) }
        // Changing only the keyed file record must not associate its PDF with an unrelated row.
        for (before, after) in [(filename + "|title", filename + "|other"), ("NSMutableArray", "UntrustedArray")] {
            var changed = raw
            // Keyed archivers may or may not intern equal strings in the object table.
            while let range = changed.range(of: Data(before.utf8)) {
                changed.replaceSubrange(range, with: after.utf8)
            }
            precondition(changed != raw && changed.count == raw.count)
            try rejects { try ForScoreShare.parse(Gzip.compress(changed)) }
        }
        print("PASS: editable, compatible, included and single shares, round trips, malformed records and budgets")
        if let prefix = CommandLine.arguments.dropFirst().first { try references(prefix) }
    }

    private static func gzipMembers() throws {
        // Independent RFC 1952 fixture with extra field, name, comment and
        // header CRC. The little-endian trailer is CRC 0xcbf43926, length 9.
        let digits = Data("123456789".utf8)
        let member = Data([31,139,8,30,0,0,0,0,0,3,2,0,42,99,116,101,115,116,0,110,111,116,101,0,210,81,
                           51,52,50,54,49,53,51,183,176,4,0,38,57,244,203,9,0,0,0])
        let decoded = try Gzip.decompress((Data([0]) + member).dropFirst(), limit: 9)
        precondition(decoded == digits)
        let encoded = try Gzip.compress(digits)
        precondition(encoded.suffix(8) == member.suffix(8))
        for index in [3, 24, 26, member.count - 8, member.count - 4] {
            var bad = member
            bad[index] ^= 0x80
            try rejects { try Gzip.decompress(bad) }
        }
        for bad in [Data(), member.dropLast(), member + Data([0]), member + member] {
            try rejects { try Gzip.decompress(bad) }
        }
        for size in [0, 65_535, 65_536, 65_537, 160_000] {
            let plain = Data(repeating: 42, count: size)
            let compressed = try Gzip.compress(plain)
            let output = try Gzip.decompress(compressed, limit: size)
            precondition(output == plain)
            try rejects { try Gzip.decompress(compressed, limit: size - 1) }
            if size > 0 {
                // A forged ISIZE must never allow expansion past the limit.
                let forged = compressed.dropLast(4) + Data([1, 0, 0, 0])
                try rejects { try Gzip.decompress(forged, limit: 1) }
            }
        }
        var nested = member
        for _ in 1..<4 { nested = try Gzip.compress(nested) }
        let header = String(format: "<--4SBV02-->%016d%016dtest.4se", 8, nested.count)
        let backup = try ForScoreBackup(data: Data(header.utf8) + nested)
        let payload = try backup.payload(of: backup.entries[0])
        precondition(payload == digits)
        try rejects { try Gzip.decompressFully(Gzip.compress(nested)) }
        print("PASS: nested backup, gzip optional fields, CRC, size, truncation, trailing bytes and expansion limits")
    }

    private static func rejects<T>(line: UInt = #line, _ parse: () throws -> T) throws {
        do { _ = try parse(); preconditionFailure("Accepted a malformed share at test line \(line)") }
        catch is PlistError {}
    }

    private static func references(_ prefix: String) throws {
        func read(_ suffix: String) throws -> ForScoreShare {
            try ForScoreShare.parse(Data(contentsOf: URL(fileURLWithPath: prefix + suffix)))
        }
        let score = try read("J.4sc.first")
        let single = try read("Add.4ss.include")
        let most = try read("Add.4ss.most")
        let full = try read("Add.4ss.include3")
        let editable = try read("Add.4ss.editable")
        let three = try read("Add.4ss.editable3")
        precondition(score.format == .score && score.entries.count == 1)
        let item = score.entries[0]
        precondition(item.pdfData?.count == 8473 && item.filename == item.title + ".pdf")
        precondition(single.entries == [full.entries[0]] && single.format == .includeScores)
        precondition(most.format == .mostCompatible && most.entries.count == 1 && most.entries[0].pdfData == nil)
        precondition(most.entries[0].identifier == single.entries[0].identifier)
        precondition(editable.format == .editable && editable.entries == [three.entries[0]])
        precondition(full.entries.map(\.title) == [item.title, "Cue & Pause", item.title])
        precondition(full.entries.map(\.title) == three.entries.map(\.title))
        precondition(full.entries.map(\.filename) == [item.filename, nil, item.filename])
        precondition(full.entries.map(\.pdfData) == [item.pdfData, nil, item.pdfData])
        precondition(Set(full.entries.compactMap(\.identifier)).count == 3)
        print("PASS: all six local reference exports, repeated rows, placeholder, occurrence IDs and identical PDF bytes")
        guard FileManager.default.fileExists(atPath: prefix + "J.4sc.meta") else { return }
        let noExtras = try read("J.4sc.noExtras")
        precondition(noExtras == score)
        for (name, key, duration, tempo) in [("meta", "B♭ minor", 83, 88), ("Cmajor", "C major", 5, 120),
                                            ("Dsharp", "D♯ major", 5025, 120)] {
            let imported = try read("J.4sc." + name)
            guard let entry = imported.entries.first, let metadata = entry.metadata else { preconditionFailure() }
            precondition(entry.pdfData == item.pdfData && entry.filename == item.filename)
            precondition(metadata.musicalKey == key && metadata.durationSeconds == duration && metadata.tempo == tempo)
            let rebuilt = try ForScoreFile.data(filename: entry.filename!, title: entry.title,
                                                pdfData: entry.pdfData!, metadata: metadata)
            let roundTrip = try ForScoreShare.parse(rebuilt)
            precondition(roundTrip == imported)
        }
        if FileManager.default.fileExists(atPath: prefix + "Add.4ss.rich3") {
            let rich = try read("Add.4ss.rich3")
            let expected = try read("J.4sc.Dsharp").entries[0]
            precondition(rich.format == .includeScores && rich.entries.count == 3)
            precondition(Set(rich.entries.compactMap(\.identifier)).count == 3)
            precondition(rich.entries.map(\.metadata) == [expected.metadata, nil, expected.metadata])
            precondition(rich.entries.map(\.pdfData) == [expected.pdfData, nil, expected.pdfData])
            precondition(rich.entries.map(\.title) == full.entries.map(\.title))
            print("PASS: real Include Scores metadata, repeated occurrences and intervening placeholder")
        }
        print("PASS: local metadata exports, keys, durations, extras off and round trips")
    }
}
