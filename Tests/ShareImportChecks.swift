import Foundation

@main
enum ShareImportChecks {
    static func main() throws {
        try gzipMembers()
        try backupPages()
        try nativePages()
        try pageButtons()
        try bookmarkReferences()
        let filename = "No. 1 & 2.pdf"
        let title = "Etude \"α\" & C♯ 𝄞"
        let pdf = Data("%PDF-1.7\n%fixture\n%%EOF".utf8)
        let single = try ForScoreFile(pdf: pdf).data(filename: filename, title: title)
        let score = try ForScoreShare.parse(single)
        precondition(score.format == .score && score.title == title)
        precondition(score.entries == [.init(title: title, filename: filename, identifier: nil, pdfData: pdf, metadata: nil)])

        func item() -> SetlistExport.Entry {
            .init(scoreID: 9, title: title, filename: filename, identifier: UUID())
        }
        let pause = SetlistExport.Entry(scoreID: nil, title: "Cue & Pause", filename: UUID().uuidString, identifier: UUID())
        let export = SetlistExport(title: "A & B", entries: [item(), pause, item()])
        let included = try export.data(for: .includeScores, filesByID: [9: .init(pdf: pdf)])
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
                                        musicalKey: "B♭ minor", durationSeconds: 83, pitchSetting: "90.0|0|C")
        let enriched = try ForScoreFile(pdf: pdf, metadata: metadata).data(filename: filename, title: title)
        let enrichedScore = try ForScoreShare.parse(enriched)
        precondition(enrichedScore.entries == [.init(title: title, filename: filename, identifier: nil,
                                                    pdfData: pdf, metadata: metadata)])
        let other = SetlistExport.Entry(scoreID: 10, title: "Other", filename: "A|B.pdf", identifier: UUID())
        let second = ForScoreMetadata(musicalKey: "D♯ major", durationSeconds: 5025)
        let mixed = SetlistExport(title: "Mix", entries: [item(), pause, other, item()])
        let archive = try mixed.data(for: .includeScores, filesByID: [9: .init(pdf: pdf, metadata: metadata), 10: .init(pdf: pdf, metadata: second)])
        let restored = try ForScoreShare.parse(archive)
        precondition(restored.entries.map(\.metadata) == [metadata, nil, second, metadata])
        precondition(restored.entries.map(\.pdfData) == [pdf, nil, pdf, pdf])
        precondition(restored.entries.map(\.identifier) == mixed.entries.map(\.identifier))
        for list in [plain, most, full] { precondition(list.entries.allSatisfy { $0.metadata == nil }) }

        // The binary plist chooses a different storage width for mixed non-ASCII
        // text. Both envelopes must preserve the full logical metadata allowance.
        let limit = ForScoreMetadata.maxTextBytes
        let boundary = ForScoreMetadata(reference: "é" + String(repeating: "x", count: limit - 2))
        let longScore = try ForScoreShare.parse(ForScoreFile(pdf: pdf, metadata: boundary)
            .data(filename: filename, title: title))
        let longList = try ForScoreShare.parse(export.data(
            for: .includeScores, filesByID: [9: .init(pdf: pdf, metadata: boundary)]))
        precondition(longScore.entries.first?.metadata == boundary)
        precondition(longList.entries.map(\.metadata) == [boundary, nil, boundary])
        // Multibyte characters can also occupy fewer UTF-16 bytes than UTF-8.
        let overLimit = String(repeating: "語", count: limit / 3 + 1)
        let longPlist = try PropertyListSerialization.data(fromPropertyList: [overLimit], format: .binary, options: 0)
        try rejects { try BinaryPlist.parse(longPlist, maxStringBytes: limit) }
        print("PASS: mixed Unicode metadata at the UTF-8 byte limit, over-limit string rejected")

        for (key, value) in [("Other.pdf|composer", "Wrong"), (filename + "|key", "C major"),
                             (filename + "|ignored", "Unknown")] {
            var fields = try ForScoreFile(pdf: pdf).fields(filename: filename, title: title)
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
        for invalid in ["../X.pdf", "/X.pdf", ".hidden.pdf", "X\\Y.pdf", "file:X.pdf", "a\u{0}.pdf", "X.txt"] {
            try rejects { try ForScoreShare.parse(ForScoreFile(pdf: pdf).data(filename: invalid, title: title)) }
        }
        for byte: UInt8 in [0, 0xff] {
            var malformed = editable
            let cue = malformed.range(of: Data("Cue".utf8))!
            malformed[cue.lowerBound] = byte
            try rejects { try ForScoreShare.parse(malformed) }
        }
        let badXML = [
            xml.replacingOccurrences(of: "score title", with: "unknown title"),
            xml.replacingOccurrences(of: "path=", with: "other="),
            xml.replacingOccurrences(of: "<forScore", with: "<!DOCTYPE forScore [<!ENTITY x 'x'>]><forScore"),
            xml.replacingOccurrences(of: "</forScore>", with: ""),
            xml.replacingOccurrences(of: "Cue", with: "&unknown;")
        ]
        for text in badXML { try rejects { try ForScoreShare.parse(Data(text.utf8)) } }
        try rejects { try ForScoreShare.parse(ForScoreFile(pdf: Data([0])).data(filename: filename, title: title)) }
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

    private static func bookmarkReferences() throws {
        let pdf = Data("%PDF-same-page".utf8)
        let logical = ".Bookmarks/17"
        func row(_ id: Int64, _ path: String) -> SetlistExport.Entry {
            .init(scoreID: id, title: "Page", filename: path, identifier: UUID())
        }
        // A leaked logical key must invalidate the entire share, even with a
        // PDF suffix and an otherwise valid score before and after it.
        for path in [logical, logical + ".pdf"] {
            try rejects { try ForScoreShare.parse(ForScoreFile(pdf: pdf).data(filename: path, title: "Page")) }
            let bad = SetlistExport(title: "Suite", entries: [row(1, "Page.pdf"), row(2, path), row(1, "Page.pdf")])
            for format in [SetlistExport.Format.editable, .mostCompatible, .includeScores] {
                try rejects { try ForScoreShare.parse(bad.data(for: format, filesByID: [1: .init(pdf: pdf), 2: .init(pdf: pdf)])) }
            }
        }

        // Two independently named exports of one physical page have identical
        // bytes and titles. Each occurrence still has its own identifier.
        let first = "Page 2.pdf", second = "Page 3.pdf"
        let list = SetlistExport(title: "Suite", entries: [row(1, first), row(2, second), row(1, first)])
        let a = ForScoreMetadata(labels: "A"), b = ForScoreMetadata(labels: "B")
        let share = try ForScoreShare.parse(list.data(for: .includeScores,
                                                     filesByID: [1: .init(pdf: pdf, metadata: a), 2: .init(pdf: pdf, metadata: b)]))
        precondition(share.entries.map(\.filename) == [first, second, first])
        precondition(share.entries.map(\.metadata) == [a, b, a])
        precondition(share.entries.map(\.identifier) == list.entries.map(\.identifier))

        // Backup imports match physical filenames only. Keep unresolved rows
        // as named pauses, including repeats, without falling back to a title.
        let paths = [first, logical, second, first, logical]
        let records = paths.map { PlistValue.dict(["FilePath": .string($0), "Title": .string("Page")]) }
        let backup = try ForScoreLibrary(plist: .dict(["&SET;Suite": .array(records)]))
        let resolved = backup.setlists[0].resolve(scoreIDs: ["Page.pdf": 9, first: 10, second: 11])
        precondition(resolved.items.map(\.scoreID) == [10, nil, 11, 10, nil])
        precondition(resolved.items.map(\.placeholderTitle) == [nil, "Page", nil, nil, "Page"])
        precondition(resolved.missing == [logical, logical])
        print("PASS: logical keys rejected in shares, independent same-page metadata and repeated backup placeholders")
    }

    private static func nativePages() throws {
        let filename = "A|B.pdf", pdf = Data("%PDF-1.7".utf8)
        let text: [String: Any] = [
            "origin.x": 0.3, "origin.y": 0.5, "size.x": 160, "size.y": 34.5,
            "text": "Andante", "fontColor": "Black", "fontSize": 16, "fontFace": "Helvetica",
            "fontWeight": 0, "layerVisible": 1, "layerID": UUID().uuidString, "kRecoverableDestination": 2
        ]
        func parse(_ key: String, _ value: Any) throws -> ForScoreShare.Entry {
            var fields = try ForScoreFile(pdf: pdf).fields(filename: filename, title: "A")
            fields[key] = value
            let plist = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            return try ForScoreShare.parse(Gzip.compress(plist)).entries[0]
        }
        let pitch = filename + "|pitch"
        for setting in ["90.0|0|C", "90.0|1|F", "0.0|2|C", "330.0|1|C"] {
            let entry = try parse(pitch, setting)
            precondition(entry.metadata == ForScoreMetadata(pitchSetting: setting))
            let encoded = try entry.metadata!.fields(filename: filename)
            precondition(encoded[pitch] as? String == setting)
        }
        for bad in ["", "90.0|3|C", "3.0|1|C", "0.0|1|G", "90.0|1|F|", "NaN|1|C"] {
            try rejects { try parse(pitch, bad) }
            try rejects { try ForScoreMetadata(pitchSetting: bad).fields(filename: filename) }
        }
        try rejects { try parse(pitch, 0) }
        try rejects { try parse(pitch, ["0.0|1|C"]) }
        let withoutCrop = try parse(filename + "|4|croppedLandscape", 0)
        precondition(withoutCrop.metadata == nil && withoutCrop.annotations == .init())
        for bad in [1, false, 0.0, "0"] as [Any] {
            try rejects { try parse(filename + "|4|croppedLandscape", bad) }
        }
        try rejects { try parse(filename + "|04|croppedLandscape", 0) }
        try rejects { try parse(filename + "|0|croppedLandscape", 0) }
        print("PASS: exact score pitch settings, rejected invalid fields and isolated Uncrop flag")
        let field = filename + "|1|textAnnotations"
        let score = try parse(field, [text])
        precondition(score.metadata == nil && score.pdfData == pdf && score.annotations.images.isEmpty)
        precondition(score.annotations.texts[1]?.map(\.text) == ["Andante"])
        for key in ["Other.pdf|1|textAnnotations", filename + "|01|textAnnotations",
                    filename + "|0|textAnnotations", filename + "|1.4se"] {
            try rejects { try parse(key, [text]) }
        }
        for (name, value) in ["other": 1, "fontSize": "large", "origin.y": Double.infinity,
                              "layerVisible": 0, "fontWeight": 3, "text": Data()] as [String: Any] {
            var malformed = text
            malformed[name] = value
            try rejects { try parse(field, [text, malformed]) }
        }
        try rejects { try parse(filename + "|1.png", Data([137, 80, 78, 71])) }
        try rejects { try parse(filename + "|1.png", [text]) }
        print("PASS: standalone native text, foreign and malformed annotation fields rejected")
    }

    private static func pageButtons() throws {
        let name = "A|B.pdf", pdf = Data("%PDF-1.7".utf8)
        let old = name + "|2|buttons", current = old + "2"
        let legacy = "0.125000|0.750000|6|Tempo|rubato|0.000000|𝄞"
        let note: [String: Any] = [
            "type": 6, "x": 0.125, "y": 0.75, "value": "Tempo|rubato", "label": "𝄞",
            "midi": [], "presets": [], "delay": 0.0, "labelStyle": 1, "kRecoverableDestination": 2
        ]
        func parse(_ entries: [String: Any]) throws -> ForScoreShare.Entry {
            var fields = try ForScoreFile(pdf: pdf).fields(filename: name, title: "A")
            fields.merge(entries) { _, new in new }
            let plist = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            return try ForScoreShare.parse(Gzip.compress(plist)).entries[0]
        }
        let buttons = [ForScoreButton(page: 1, x: 0.125, y: 0.75, label: "𝄞", isRing: true, action: .note("Tempo|rubato"))]
        let entry = try parse([old: [legacy], current: [note]])
        precondition(entry.annotations.buttons == buttons && entry.metadata == nil && entry.pdfData == pdf)
        let fields = try ForScoreFile(pdf: pdf, buttons: buttons).fields(filename: name, title: "A")
        precondition(fields[old] as? [String] == [legacy])
        let row = SetlistExport.Entry(scoreID: 1, title: "A", filename: name, identifier: UUID())
        let setlist = SetlistExport(title: "Set", entries: [row])
        let included = try setlist.data(for: .includeScores, filesByID: [1: .init(pdf: pdf, buttons: buttons)])
        let restored = try ForScoreShare.parse(included)
        precondition(restored.entries[0].annotations == entry.annotations)
        var style = note
        style["labelStyle"] = 1.0
        let coalesced = try parse([old: [legacy], current: [style]])
        precondition(coalesced.annotations.buttons == buttons)
        for invalid in [true, 0.99] as [Any] {
            style["labelStyle"] = invalid
            try rejects { try parse([old: [legacy], current: [style]]) }
        }
        // Equal NSNumbers in two scores can resolve to one keyed archive object.
        let other = SetlistExport.Entry(scoreID: 2, title: "B", filename: "B.pdf", identifier: UUID())
        let two = SetlistExport(title: "Two", entries: [row, other])
        let edge = ForScoreButton(page: 0, x: 1, y: 0.3, label: "", isRing: false, action: .note("Cue"))
        let rating = ForScoreMetadata(rating: 1)
        let pair = try two.data(for: .includeScores, filesByID: [1: .init(pdf: pdf, buttons: [edge]), 2: .init(pdf: pdf, metadata: rating)])
        let decodedPair = try ForScoreShare.parse(pair)
        precondition(decodedPair.entries[0].annotations.buttons == [edge] && decodedPair.entries[1].metadata == rating)
        try rejects { try parse([old: [legacy]]) }
        try rejects { try parse([current: [note]]) }
        try rejects { try parse([old: [legacy + "x"], current: [note]]) }
        for (key, value) in ["x": -1.0, "y": 1.01, "labelStyle": 2, "extra": true, "type": 1234,
                             "delay": 1, "presets": ["foreign"], "midi": [0], "kRecoverableDestination": 9]
                                as [String: Any] {
            var malformed = note
            malformed[key] = value
            try rejects { try parse([old: [legacy], current: [malformed]]) }
        }
        func navigation(_ target: String) throws -> ForScoreShare.Entry {
            var button = note
            button["type"] = 7
            button["value"] = target
            return try parse([old: ["0.125000|0.750000|7|\(target)|0.000000|𝄞"], current: [button]])
        }
        for (index, turn) in ["0": ForScoreButton.Navigation.nextScore, "1": .previousScore, "2": .partialTurn, "4": .fullTurn] {
            let result = try navigation(index)
            precondition(result.annotations.buttons.first?.action == .navigation(turn))
        }
        try rejects { try navigation("3") }
        let imported = try navigation(#"{"uri":"x-coredata://sender/Score/p7","path":"A|B.pdf","page":3}"#)
        precondition(imported.annotations.buttons[0].action == .goTo(page: 2))
        let sent = try ForScoreFile(pdf: pdf, buttons: imported.annotations.buttons).fields(filename: name, title: "A")
        let encoded = (sent[current] as! [[String: Any]])[0]["value"] as! String
        let target = try JSONSerialization.jsonObject(with: Data(encoded.utf8)) as! [String: Any]
        precondition(target.count == 2 && target["path"] as? String == name && target["page"] as? Int == 3)
        try rejects { try navigation(#"{"path":"Other.pdf","page":3}"#) }
        try rejects { try navigation(#"{"path":"A|B.pdf","page":true}"#) }
        try rejects { try navigation(#"{"path":"A|B.pdf","page":0}"#) }
        func commands(_ fields: [[String: Any]]) throws -> [ForScoreButton] {
            var midi = note
            midi["type"] = 5
            midi["value"] = nil
            midi["midi"] = fields
            return try parse([old: ["0.125000|0.750000|5||0.000000|𝄞"], current: [midi]]).annotations.buttons
        }
        let sequence: [[String: Any]] = [
            ["kind": "programChange", "channel": 3, "msb": 11, "lsb": 25, "value": 57],
            ["kind": "controlChange", "channel": 2, "cc": 7, "value": 83],
            ["kind": "delay", "value": 42], ["kind": "songSelect", "value": 19],
            ["kind": "hex", "value": "C0 2A"], ["kind": "delay", "value": 9],
            ["kind": "programChange", "channel": -1, "msb": -1, "lsb": -1, "value": 51],
            ["kind": "programChange", "channel": 2, "msb": -1, "lsb": -1, "value": 23],
            ["kind": "programChange", "channel": -1, "msb": -1, "lsb": -1, "value": -1],
            ["kind": "controlChange", "channel": -1, "cc": -1, "value": -1],
            ["kind": "controlChange", "channel": -1, "cc": 7, "value": -1],
            ["kind": "songSelect", "value": -1], ["kind": "songSelect", "value": -1],
            ["kind": "delay", "value": -1], ["kind": "hex", "value": ""],
            ["kind": "songSelect", "value": 0], ["kind": "delay", "value": 0]
        ]
        let midiButtons = try commands(sequence)
        let exported = try ForScoreFile(pdf: pdf, buttons: midiButtons).fields(filename: name, title: "A")
        let records = (exported[current] as! [[String: Any]])[0]["midi"] as! NSArray
        precondition(records.isEqual(to: sequence))
        let coded = try ForScoreFile(pdf: pdf, buttons: midiButtons).data(filename: name, title: "A")
        let decoded = try ForScoreShare.parse(coded)
        precondition(decoded.entries[0].annotations.buttons == midiButtons)
        let invalid: [[String: Any]] = [
            ["kind": "delay", "value": 60001], ["kind": "unknown", "value": 42],
            ["kind": "programChange", "channel": 0, "msb": -1, "lsb": -1, "value": 1],
            ["kind": "programChange", "channel": -1, "msb": -1, "lsb": 128, "value": 0],
            ["kind": "programChange", "channel": 1, "msb": -2, "lsb": -1, "value": -1],
            ["kind": "programChange", "channel": 1, "lsb": -1, "value": 0],
            ["kind": "controlChange", "channel": 1, "cc": 128, "value": 83],
            ["kind": "controlChange", "channel": 1, "cc": 7, "value": 3.5],
            ["kind": "songSelect"], ["kind": "songSelect", "value": true],
            ["kind": "songSelect", "value": -2], ["kind": "delay", "value": -2],
            ["kind": "controlChange", "channel": -1, "cc": -2, "value": -1],
            ["kind": "songSelect", "value": 19, "extra": 1],
            ["kind": "hex", "value": "C0"], ["kind": "hex", "value": "C0 80"]
        ]
        for bad in invalid {
            try rejects { try commands(sequence + [bad]) }
        }
        func action(_ kind: Int, _ value: String, _ delay: Int) throws -> ForScoreButton.Action {
            var control = note
            control["type"] = kind
            control["delay"] = Double(delay)
            control["value"] = value.isEmpty ? nil : value
            let legacy = "0.125000|0.750000|\(kind)|\(value)|\(delay).000000|𝄞"
            return try parse([old: [legacy], current: [control]]).annotations.buttons[0].action
        }
        let controls: [(Int, String, Int, ForScoreButton.Action)] = [
            (1, "", 0, .metronome(tempo: 0, delay: 0)), (1, "123", 25, .metronome(tempo: 123, delay: 25)),
            (2, "", 0, .tempo("")), (2, "111", 0, .tempo("111")),
            (1, "300", 135, .metronome(tempo: 300, delay: 135)),
            (4, "0.-1.0", 0, .pitch(note: 0, style: .standard, octave: .middle)),
            (4, "12.0.1", 0, .pitch(note: 12, style: .clarinet, octave: .lower)),
            (4, "3.0.0", 0, .pitch(note: 3, style: .clarinet, octave: .middle)),
            (4, "2.1.2", 0, .pitch(note: 2, style: .piano, octave: .higher)),
            (4, "2.2.2", 0, .pitch(note: 2, style: .tone, octave: .higher)),
            (3, "", 0, .playAudio(time: 0, delay: 0)), (8, "", 0, .seekAudio(time: 0)),
            (3, "15", 2, .playAudio(time: 15, delay: 2)), (8, "15", 0, .seekAudio(time: 15)),
            (9, "https://example.invalid", 0, .openLink("https://example.invalid"))
        ]
        for (type, raw, start, expected) in controls {
            let imported = try action(type, raw, start)
            precondition(imported == expected)
            let control = ForScoreButton(page: 1, x: 0.125, y: 0.75, label: "𝄞", isRing: true, action: imported)
            let encoded = try ForScoreFile(pdf: pdf, buttons: [control]).fields(filename: name, title: "A")
            let row = (encoded[current] as! [[String: Any]])[0]
            precondition(row["value"] as? String == (raw.isEmpty ? nil : raw))
            precondition(encoded[old] as? [String] == ["0.125000|0.750000|\(type)|\(raw)|\(start).000000|𝄞"])
        }
        for (type, raw, start) in [(1, "-1", 0), (2, "inf", 0), (3, "15", -1), (8, "15", 1),
                                   (4, "0.-1.2", 0), (4, "1.99.0", 0), (4, "12..0", 0), (4, "13.0.0", 0), (4, "1.0.99", 0),
                                   (3, "-1", 0), (9, "file:///file.pdf", 0), (9, "invalid", 0)] {
            try rejects { try action(type, raw, start) }
        }
        print("PASS: paired page buttons, included files and malformed button rejection")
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

    private static func backupPages() throws {
        func backup(_ names: [String]) throws -> ForScoreBackup {
            var data = Data("<--4SBV02-->".utf8)
            let payload = try Gzip.compress(Data([1]))
            for name in names {
                data.append(contentsOf: String(format: "%016d%016d", name.utf8.count, payload.count).utf8)
                data.append(contentsOf: name.utf8)
                data.append(payload)
            }
            return try ForScoreBackup(data: data)
        }
        let score = "A|B.pdf"
        let valid = ["A|B.pdf|2.png", "A|B.pdf|1.4se", "A|B.pdf|1.png"]
        let pages = try backup(valid).pageDrawings()[score]!
        precondition(pages.map(\.page) == [1, 2])
        precondition(pages[0].png != nil && pages[0].layerArchive != nil && pages[1].layerArchive == nil)
        for extra in ["1.png", "01.4se", "0.png", "x.4se"] {
            try rejects { try backup(valid + [score + "|" + extra]).pageDrawings() }
        }
        let texts = PlistValue.array([.dict(["text": .string("Cue"), "origin.x": .real(0.5), "origin.y": .real(0.2)])])
        for extra in ["01", "x"] {
            let library = try ForScoreLibrary(plist: .dict([
                "A|B.pdf|1|textAnnotations": texts, "A|B.pdf|" + extra + "|textAnnotations": texts
            ]))
            precondition(library.invalidTextScores.contains(score))
        }
        print("PASS: paired backup drawings and rejection of incomplete or ambiguous annotation pages")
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
            let rebuilt = try ForScoreFile(pdf: entry.pdfData!, metadata: metadata).data(filename: entry.filename!, title: entry.title)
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
