import Foundation

@main
enum IndexChecks {
    static func main() async throws {
        try checkIndexBrowser()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ text: String, ext: String = "csv") throws -> DiskFile {
            let url = folder.appendingPathComponent("Index.\(ext)")
            try text.write(to: url, atomically: true, encoding: .utf8)
            return try DiskFile(url: url)
        }

        let other = try write("Here,1", ext: "txt")
        let unsupported = try? await BookmarkIndex.load(other)
        precondition(unsupported == nil)
        for ext in ["csv", "TSV"] {
            let separator = ext == "csv" ? "," : "\t"
            let multiline = "\"Part, I\r\nPart II\"\(separator)2\r\nNext\(separator)3"
            let parsed = try await BookmarkIndex.load(write(multiline, ext: ext))
            precondition(parsed.count == 2 && parsed.current == ["Part, I\r\nPart II", "2"])
            let broken = try write(multiline + "\n\"broken", ext: ext)
            let malformed = try? await BookmarkIndex.load(broken)
            precondition(malformed == nil)
            let text = "\u{FEFF}Title,Start,End\r\n\"Section, \"\"A\"\"\",2,3\r\nHere,4,"
                .replacingOccurrences(of: ",", with: separator)
            let file = try write(text, ext: ext)
            var index = try await BookmarkIndex.load(file)
            precondition(index.count == 3 && index.current == ["Title", "Start", "End"] && !index.canSave)
            index.header = 1
            index.assign(.title, to: 0)
            precondition(!index.canSave && !index.choices(for: 1).contains(.title))
            index.assign(.title, to: 1)
            precondition(index.columns[1] == nil)
            index.assign(.start, to: 1)
            precondition(index.canSave && index.preview(pageCount: 4) == 1)
            let pagesOnly = try index.entries(pageCount: 4)
            precondition(pagesOnly.map(\.start) == [1, 3] && pagesOnly.allSatisfy { $0.end == nil })
            index.assign(.end, to: 2)
            index.record = 1
            precondition(index.preview(pageCount: 4) == 3)
            index.offset = 1
            precondition(index.preview(pageCount: 4) == nil && index.display(1) == "5" && index.display(2) == "")
            precondition((try? index.entries(pageCount: 4)) == nil)
            index.footer = 1
            precondition(index.count == 1 && index.record == 0 && index.display(1) == "3" && index.display(2) == "4")
            index.offset = -1
            precondition(index.display(1) == "1" && index.display(2) == "2")
            index.offset = 0
            index.footer = 0
            let entries = try index.entries(pageCount: 4)
            precondition(entries == [BookmarkIndexEntry(title: "Section\(separator) \"A\"", start: 1, end: 2),
                                     BookmarkIndexEntry(title: "Here", start: 3, end: nil)])
            index.assign(nil, to: 1)
            precondition(!index.canSave && index.preview(pageCount: 4) == nil)
            index.record = -1
            precondition(index.record == 0)
            index.header = Int.max
            index.footer = Int.max
            index.record = Int.max
            precondition(index.count == 1 && index.current[0] == "Here")
            _ = try write(text + "\nReplacement,1,", ext: ext)
            let stale = try? await BookmarkIndex.load(file)
            precondition(stale == nil)
        }
        // A combined column of single page numbers creates independent Items.
        func combined(_ text: String) async throws -> BookmarkIndex {
            var index = try await BookmarkIndex.load(write(text))
            index.assign(.title, to: 0)
            index.assign(.range, to: 1)
            return index
        }
        var span = try await combined("Ribbon,2-3\nTail,4")
        precondition(span.canSave && span.preview(pageCount: 4) == nil && span.display(1) == "2-3")
        span.record = 1
        precondition(span.preview(pageCount: 4) == 3)
        let tail = try span.entries(pageCount: 4)
        precondition(tail == [BookmarkIndexEntry(title: "Tail", start: 3, end: 3)])
        span.footer = 1
        let omitted = try span.entries(pageCount: 4)
        precondition(omitted.isEmpty)

        let pairs = ["2/3", "2–3", "2 - 3", "2:3", "2+3", "2..3", "2 3", "3/2"]
        var separators = try await combined(pairs.map { "Range," + $0 }.joined(separator: "\n"))
        for i in pairs.indices {
            separators.record = i
            precondition(separators.display(1) == pairs[i] && separators.preview(pageCount: 4) == nil)
        }
        let rejected = try separators.entries(pageCount: 4)
        precondition(rejected.isEmpty)

        var ascending = try await combined("First,1\nThird,3")
        let singles = try ascending.entries(pageCount: 4)
        precondition(singles == [BookmarkIndexEntry(title: "First", start: 0, end: 0),
                                 BookmarkIndexEntry(title: "Third", start: 2, end: 2)])
        ascending.offset = 1
        ascending.header = 1
        precondition(ascending.display(1) == "4" && ascending.preview(pageCount: 4) == 3)
        let shifted = try ascending.entries(pageCount: 4)
        precondition(shifted == [BookmarkIndexEntry(title: "Third", start: 3, end: 3)])
        print("PASS: combined page mapping, omitted non-pages, independent Items and bounded offsets")

        var bounds = try await BookmarkIndex.load(write("Bounds,1,3,2"))
        bounds.assign(.title, to: 0)
        bounds.assign(.start, to: 1)
        bounds.assign(.end, to: 2)
        bounds.assign(.range, to: 3)
        precondition(bounds.columns == [0: .title, 3: .range] && bounds.preview(pageCount: 4) == 1)
        let both = try bounds.entries(pageCount: 4)
        precondition(both == [BookmarkIndexEntry(title: "Bounds", start: 1, end: 1)])
        bounds.assign(.start, to: 1)
        precondition(bounds.columns == [0: .title, 1: .start, 3: .end] && !bounds.choices(for: 2).contains(.end))
        let split = try bounds.entries(pageCount: 4)
        precondition(split == [BookmarkIndexEntry(title: "Bounds", start: 0, end: 1)])
        bounds.assign(.range, to: 3)
        bounds.assign(.end, to: 2)
        precondition(bounds.columns == [0: .title, 2: .end, 3: .start] && !bounds.choices(for: 1).contains(.start))
        let reversed = try bounds.entries(pageCount: 4)
        precondition(reversed == [BookmarkIndexEntry(title: "Bounds", start: 1, end: 2)])

        bounds.assign(.range, to: 2)
        bounds.assign(.end, to: 3)
        precondition(bounds.columns == [0: .title, 2: .start, 3: .end] && bounds.preview(pageCount: 4) == 2)
        let pageOnly = try bounds.entries(pageCount: 4)
        precondition(pageOnly == [BookmarkIndexEntry(title: "Bounds", start: 2, end: nil)])
        print("PASS: combined assignment, split endpoints and a reversed pair imported as a Page")

        let metadata = "Section,1,3,QA Composer,QA Genre,QA Tag,QA Label,QA Ref,3,2"
        let fields: [BookmarkIndex.Field] = [
            .title, .start, .end, .composers, .genres, .tags, .labels, .reference, .rating, .difficulty
        ]
        func mapMetadata(_ text: String) async throws -> BookmarkIndex {
            var draft = try await BookmarkIndex.load(write(text))
            for (column, field) in fields.enumerated() { draft.assign(field, to: column) }
            return draft
        }
        var mapped = try await mapMetadata(metadata + "\nHere,4,,,,,,,,")
        let items = try mapped.entries(pageCount: 4)
        precondition(items == [
            BookmarkIndexEntry(title: "Section", start: 0, end: 2, composer: "QA Composer", genres: "QA Genre",
                               tags: "QA Tag", labels: "QA Label", reference: "QA Ref", rating: 3, difficulty: 2),
            BookmarkIndexEntry(title: "Here", start: 3, end: nil)
        ])
        mapped.assign(.range, to: 1)
        precondition(mapped.columns[1] == .range && mapped.columns[2] == nil && mapped.canSave)
        let combinedMetadata = try mapped.entries(pageCount: 4)
        var singleItem = items[0]
        singleItem.end = singleItem.start
        precondition(combinedMetadata == [singleItem, BookmarkIndexEntry(title: "Here", start: 3, end: 3)])
        mapped.assign(.start, to: 2)
        precondition(mapped.columns[1] == .end && mapped.columns[2] == .start && mapped.canSave)
        mapped = try await mapMetadata("Section,1,3,\"A, B\",,,,,5,4")
        let reset = try mapped.entries(pageCount: 4)
        precondition(mapped.display(9) == "0" && reset[0].difficulty == 0 && reset[0].composer == "A, B")
        let backwards = try await mapMetadata("Reverse,3,2,Composer,,,,,,")
        do {
            _ = try backwards.entries(pageCount: 4)
            preconditionFailure("A reversed range with metadata requires the Page prompt")
        } catch is BookmarkIndex.IncompatibleMetadata {}
        let asItem = try backwards.entries(pageCount: 4, pageMetadata: .keep)
        let asPage = try backwards.entries(pageCount: 4, pageMetadata: .discard)
        precondition(asItem == [BookmarkIndexEntry(title: "Reverse", start: 2, end: 2, composer: "Composer")])
        precondition(asPage == [BookmarkIndexEntry(title: "Reverse", start: 2, end: nil)])
        let mixed = try await mapMetadata(metadata + "\nPage,4,,Composer,,,,,,\nPlain,2,,,,,,,,")
        for _ in 0..<2 {
            do {
                _ = try mixed.entries(pageCount: 4)
                preconditionFailure("Cancel must leave the mapping unresolved")
            } catch is BookmarkIndex.IncompatibleMetadata {}
        }
        let kept = try mixed.entries(pageCount: 4, pageMetadata: .keep)
        let discarded = try mixed.entries(pageCount: 4, pageMetadata: .discard)
        let plain = BookmarkIndexEntry(title: "Plain", start: 1, end: nil)
        precondition(kept == [items[0], BookmarkIndexEntry(title: "Page", start: 3, end: 3, composer: "Composer"), plain])
        precondition(discarded == [items[0], BookmarkIndexEntry(title: "Page", start: 3, end: nil), plain])
        var noEnd = try await mapMetadata(metadata)
        noEnd.assign(nil, to: 2)
        let keptAll = try noEnd.entries(pageCount: 4, pageMetadata: .keep)
        var single = items[0]
        single.end = single.start
        precondition(keptAll == [single])
        for row in ["Short,1,3", "Item,1,3,,,,,,6,1",
                    "Item,1,3,,,,,,x,2", "Item,1,3,,,,,,0,-1", "Item,1,3,,,,,,0,5", "Item,1,3,,,,,a\0b,,"] {
            let draft = try await mapMetadata(metadata + "\n" + row)
            precondition((try? draft.entries(pageCount: 4)) == nil)
        }
        print("PASS: Item metadata, scale handling, blank fields, Keep, Discard, Cancel and malformed row rejection")

        for row in [" ,1,", "Bad,0,", "Bad,2,0", "Bad,2,-1", "Bad,2,x", "Bad,2", "Bad,2,5", "Bad,\(Int.max),"] {
            var index = try await BookmarkIndex.load(write("Good,1,\n" + row))
            index.assign(.title, to: 0)
            index.assign(.start, to: 1)
            index.assign(.end, to: 2)
            if row.contains(String(Int.max)) { index.offset = 1 }
            do {
                _ = try index.entries(pageCount: 4)
                preconditionFailure("A bad second row must block the entire import")
            } catch {
                precondition(error.localizedDescription.contains("record 2"))
            }
        }
        for text in ["", "\"Incomplete,1", "First,1\nBad\"quote,2"] {
            let malformed = try? await BookmarkIndex.load(write(text))
            precondition(malformed == nil)
        }
        print("PASS: Indexes CSV and TSV mapping, skips, offsets, page previews, ranges and stale file rejection")
    }
}
