import Foundation

/// Run with scripts/check-annotation.
@main
struct StampDrawingChecks {
    private static func checkBrushPreferences() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = StampBrush(defaults: defaults)
        precondition(initial.showsPreview && !initial.isErasing && initial.diameter == 51)
        var edit = initial
        edit.diameter = 12
        edit.showsPreview = false
        edit.isErasing = true
        edit.diameter = 70
        edit.saveChanges(since: initial, in: defaults)
        var draw = StampBrush(defaults: defaults)
        precondition(!draw.isErasing && draw.diameter == 12 && !draw.showsPreview)
        draw.isErasing = true
        precondition(draw.diameter == 70)

        // A size change in an older window must not reset preview or eraser.
        var other = initial
        other.diameter = 51.5
        other.saveChanges(since: initial, in: defaults)
        var latest = StampBrush(defaults: defaults)
        precondition(latest.diameter == 51.5 && !latest.showsPreview)
        latest.isErasing = true
        precondition(latest.diameter == 70)
        print("PASS: stamp drawing and editing share sizes and preview, always reopening on pen")
    }

    @MainActor static func main() throws {
        checkBrushPreferences()
        var brush = StampBrush()
        precondition(!brush.isErasing && brush.diameter == 51)
        brush.diameter = 200
        precondition(brush.diameter == 102)
        brush.isErasing = true
        precondition(brush.diameter == 38)
        brush.diameter = 0
        precondition(brush.diameter == 1)
        brush.diameter = 58
        brush.isErasing = false
        precondition(brush.diameter == 102)
        brush.diameter = .nan
        precondition(brush.diameter == 102)
        brush.isErasing = true
        precondition(brush.diameter == 58)

        precondition(StampBrush.sample(0, 0, 0, 0) == nil)
        let black = StampBrush.sample(0, 0, 0, 255)!
        precondition(black.red == 0 && black.green == 0 && black.blue == 0 && black.alpha == 1)
        let sample = StampBrush.sample(32, 64, 128, 128)!
        precondition(sample.red == 0.25 && sample.green == 0.5 && sample.blue == 1 && sample.alpha == 128.0 / 255)
        print("PASS: stamp brush limits, independent pen and eraser sizes, transparent and premultiplied colour samples")

        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let palette = CustomStamps(directory: folder)
        let image = Data([5, 11, 23, 255])
        let id = palette.storePNG(image)!
        let stale = CustomStamps(directory: folder)
        let second = palette.storePNG(Data([128]))!
        precondition(!stale.remove([id]) && !stale.resetOrder())
        precondition(CustomStamps(directory: folder).ids == [id, second])
        let builtIns = ["music.flat", "music.half", "music.dottedHalf"]
        precondition(palette.orderedIDs(including: builtIns) == builtIns + [id, second])
        palette.place(id, relativeTo: "music.half", after: true, including: builtIns)
        precondition(palette.orderedIDs(including: builtIns) == ["music.flat", "music.half", id, "music.dottedHalf", second])
        palette.place(id, relativeTo: "music.flat", including: builtIns)
        let moved = CustomStamps(directory: folder)
        precondition(moved.orderedIDs(including: builtIns) == [id] + builtIns + [second])
        precondition(moved.ids == [id, second], "Palette order changed the legacy custom index")
        palette.remove([id])
        let reopened = CustomStamps(directory: folder)
        precondition(reopened.ids == [second])
        precondition(reopened.orderedIDs(including: builtIns) == builtIns + [second])
        let order = folder.appendingPathComponent("order.json")
        try Data("invalid".utf8).write(to: order)
        let recovered = CustomStamps(directory: folder)
        precondition(recovered.orderedIDs(including: builtIns) == builtIns + [second])
        try JSONEncoder().encode([id, second, second, "music.missing"]).write(to: order)
        let restored = CustomStamps(directory: folder)
        precondition(restored.orderedIDs(including: builtIns) == [second] + builtIns)
        restored.place(second, relativeTo: "music.dottedHalf", including: builtIns)
        precondition(restored.orderedIDs(including: builtIns) == builtIns + [second])
        print("PASS: stamp insertion, drag order, legacy index, missing and duplicate ID recovery")
        let artwork = try Data(contentsOf: reopened.imageURL(for: id))
        precondition(artwork == image, "Removing a palette item erased artwork used by a saved mark")

        let index = folder.appendingPathComponent("index.json")
        let mixed = [second, "sf.eyeglasses"]
        let mixedIndex = try JSONEncoder().encode(mixed)
        try mixedIndex.write(to: index)
        let paletteToReset = CustomStamps(directory: folder)
        precondition(paletteToReset.place(second, relativeTo: "music.flat", including: builtIns))
        precondition(paletteToReset.resetOrder())
        precondition(paletteToReset.orderedIDs(including: builtIns) == builtIns + mixed)
        let cleared = try JSONDecoder().decode([String].self, from: Data(contentsOf: order))
        let keptIndex = try Data(contentsOf: index)
        let keptPNG = try Data(contentsOf: paletteToReset.imageURL(for: second))
        precondition(cleared.isEmpty && keptIndex == mixedIndex && keptPNG == Data([128]))
        try Data("malformed".utf8).write(to: order)
        precondition(CustomStamps(directory: folder).resetOrder())
        precondition(CustomStamps(directory: folder).orderedIDs(including: builtIns) == builtIns + mixed)
        print("PASS: reset ordering only while preserving image bytes and mixed custom index")

        // Failed writes must not report a successful gesture or destroy membership.
        try fm.removeItem(at: order)
        try fm.createDirectory(at: order, withIntermediateDirectories: false)
        precondition(!restored.place(second, relativeTo: "music.flat", including: builtIns))
        precondition(restored.orderedIDs(including: builtIns) == builtIns + [second])
        precondition(!paletteToReset.resetOrder())
        try fm.removeItem(at: order)
        let partial = Data("[\"img.partial\",".utf8)
        try partial.write(to: index)
        let unreadable = CustomStamps(directory: folder)
        precondition(!unreadable.resetOrder() && !fm.fileExists(atPath: order.path))
        precondition(unreadable.storePNG(Data([64])) == nil)
        precondition(!reopened.remove([second]))
        let preserved = try Data(contentsOf: index)
        precondition(preserved == partial && reopened.ids == [second])
        print("PASS: rejected stale deletion, malformed index replacement and failed drag persistence")

        // Make index replacement fail after writing a new PNG.
        try fm.removeItem(at: index)
        try fm.createDirectory(at: index, withIntermediateDirectories: false)
        let before = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        precondition(reopened.storePNG(Data([64])) == nil)
        let after = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        precondition(before == after && reopened.ids == [second])
        print("PASS: placed stamp artwork survives palette deletion, failed index replacement rolls back")

        try checkBatch(in: folder.appendingPathComponent("batch"), stock: builtIns)
        try checkPublication(in: folder.appendingPathComponent("edits"), stock: builtIns)
        try checkConflicts(in: folder.appendingPathComponent("stale"), stock: builtIns)
        try checkFutureOrder(in: folder.appendingPathComponent("future"), stock: builtIns)
    }

    private static func snapshot(_ folder: URL) throws -> [String: Data] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    @MainActor private static func checkBatch(in folder: URL, stock: [String]) throws {
        let palette = CustomStamps(directory: folder)
        let green = Data([0, 255, 0])
        let pink = Data([255, 128, 192])
        let prior = palette.storePNG(Data([1]))!
        let stale = CustomStamps(directory: folder)
        precondition(palette.remove([stock[0]], including: stock))
        let added = palette.insertPNGs([green, pink], after: stock[1], including: stock)!
        precondition(added.count == 2 && added[0] != added[1])
        let tail = palette.insertPNGs([pink], after: nil, including: stock)!
        let reopened = CustomStamps(directory: folder)
        precondition(reopened.ids == [prior] + added + tail)
        let order = [stock[1]] + added + [stock[2], prior] + tail
        precondition(reopened.orderedIDs(including: stock) == order)
        let images = try added.map { try Data(contentsOf: reopened.imageURL(for: $0)) }
        precondition(images == [green, pink])

        let before = try snapshot(folder)
        precondition(stale.insertPNGs([green, pink], after: nil, including: stock) == nil)
        precondition(reopened.insertPNGs([green, pink], after: stock[0], including: stock) == nil)
        precondition(reopened.insertPNGs([], after: nil, including: stock) == nil)
        // Second image fails after the first was staged. No orphan PNG or partial order.
        precondition(reopened.insertPNGs([green, Data()], after: prior, including: stock) == nil)
        let after = try snapshot(folder)
        precondition(before == after && reopened.orderedIDs(including: stock) == order)
        print("PASS: ordered batch stamp insertion, append, stale anchor and failed second image rollback")
    }

    @MainActor private static func checkPublication(in folder: URL, stock: [String]) throws {
        let palette = CustomStamps(directory: folder)
        let index = folder.appendingPathComponent("index.json")
        let order = folder.appendingPathComponent("order.json")
        let original = Data([42])
        let edited = Data([43])
        let first = palette.storePNG(original)!
        let copy = palette.publish(original, source: first, replacing: false, including: stock)!
        precondition(copy != first && palette.ids == [first, copy])
        let changed = palette.publish(edited, source: first, replacing: true, including: stock)!
        precondition(changed != first && palette.orderedIDs(including: stock) == stock + [changed, copy])
        let legacy = try JSONDecoder().decode([String].self, from: Data(contentsOf: order))
        precondition(legacy == stock + [changed, copy])
        precondition(palette.publish(edited, source: first, replacing: true, including: stock) == nil)

        let duplicate = palette.publish(original, source: stock[0], replacing: false, including: stock)!
        let replacement = palette.publish(edited, source: stock[1], replacing: true, including: stock)!
        let expected = [stock[0], duplicate, replacement, stock[2], changed, copy]
        let reopened = CustomStamps(directory: folder)
        precondition(reopened.orderedIDs(including: stock) == expected)
        precondition(!reopened.remove([stock[0]]))
        precondition(!reopened.remove([stock[1], changed], including: stock))
        precondition(reopened.publish(edited, source: stock[1], replacing: false, including: stock) == nil)
        precondition(reopened.remove([stock[0], copy], including: stock))
        precondition(reopened.place(changed, relativeTo: duplicate, including: stock))
        precondition(reopened.remove([changed]))
        let kept = CustomStamps(directory: folder)
        precondition(kept.orderedIDs(including: stock) == [duplicate, replacement, stock[2]])
        let members = try JSONDecoder().decode([String].self, from: Data(contentsOf: index))
        precondition(members == [duplicate, replacement])
        precondition(kept.resetOrder() && kept.orderedIDs(including: stock) == stock + members)
        for (id, bytes) in [(first, original), (copy, original), (changed, edited), (duplicate, original), (replacement, edited)] {
            let archived = try Data(contentsOf: kept.imageURL(for: id))
            precondition(archived == bytes)
        }

        // A symbol assigned to the personal grid can be edited into a PNG.
        let symbol = "sf.eyeglasses"
        try JSONEncoder().encode([symbol]).write(to: index)
        let symbols = CustomStamps(directory: folder)
        let image = symbols.publish(edited, source: symbol, replacing: true, including: stock)!
        precondition(symbols.ids == [image])
        precondition(symbols.remove([stock[1]], including: stock))
        precondition(CustomStamps(directory: folder).orderedIDs(including: stock) == [stock[0], stock[2], image])
        for damaged in [#"{"version":9,"ids":[],"hidden":["music.flat"]}"#,
                        #"{"version":1,"ids":["music.flat"],"hidden":["music.flat"]}"#] {
            try Data(damaged.utf8).write(to: order)
            precondition(CustomStamps(directory: folder).orderedIDs(including: stock) == stock + [image])
        }
        print("PASS: stamp edits, duplication, mixed removal, archived artwork, stock reset and order recovery")
    }

    @MainActor private static func checkFutureOrder(in folder: URL, stock: [String]) throws {
        let first = CustomStamps(directory: folder).storePNG(Data([17]))!
        let order = folder.appendingPathComponent("order.json")
        for future in [#"{"version":9,"ids":[],"hidden":["music.flat"]}"#,
                       #"{"version":9,"layout":{"slots":[]}}"#] {
            try Data(future.utf8).write(to: order)
            let palette = CustomStamps(directory: folder)
            let before = try snapshot(folder)
            precondition(palette.orderedIDs(including: stock) == stock + [first])
            precondition(!palette.place(first, relativeTo: stock[0], including: stock),
                         "A move replaced an unsupported stamp order")
            precondition(!palette.remove([first], including: stock))
            precondition(palette.publish(Data([18]), source: first, replacing: true, including: stock) == nil)
            precondition(palette.publish(Data([19]), source: stock[0], replacing: false, including: stock) == nil)
            precondition(palette.storePNG(Data([20])) == nil)
            precondition(!palette.resetOrder())
            let after = try snapshot(folder)
            precondition(before == after && palette.ids == [first])
        }
        print("PASS: future stamp order versions preserve membership, layout and artwork")
    }

    @MainActor private static func checkConflicts(in folder: URL, stock: [String]) throws {
        let fm = FileManager.default
        let bytes = Data([21])
        let order = folder.appendingPathComponent("order.json")
        let palette = CustomStamps(directory: folder)
        let first = palette.storePNG(bytes)!
        func reject(_ stale: CustomStamps) throws {
            let before = try fm.contentsOfDirectory(atPath: folder.path).sorted()
            precondition(stale.publish(bytes, source: first, replacing: true, including: stock) == nil)
            precondition(stale.publish(bytes, source: stock[0], replacing: false, including: stock) == nil)
            precondition(!stale.remove([first, stock[0]], including: stock) && !stale.resetOrder())
            let after = try fm.contentsOfDirectory(atPath: folder.path).sorted()
            precondition(before == after)
        }
        let staleIndex = CustomStamps(directory: folder)
        let second = palette.storePNG(bytes)!
        try reject(staleIndex)
        let staleOrder = CustomStamps(directory: folder)
        precondition(palette.place(second, relativeTo: stock[0], including: stock))
        try reject(staleOrder)
        let live = CustomStamps(directory: folder)
        precondition(live.orderedIDs(including: stock) == [second] + stock + [first])
        try fm.removeItem(at: live.imageURL(for: first))
        precondition(live.publish(bytes, source: first, replacing: true, including: stock) == nil)
        precondition(live.publish(bytes, source: first, replacing: false, including: stock) == nil)
        precondition(live.publish(Data(), source: second, replacing: true, including: stock) == nil)
        try fm.removeItem(at: order)
        try fm.createDirectory(at: order, withIntermediateDirectories: false)
        try reject(CustomStamps(directory: folder))
        precondition(CustomStamps(directory: folder).ids == [first, second])
        print("PASS: stale membership and order, missing artwork and unwritable order leave the palette intact")
    }
}
