import Foundation

/// Run with scripts/check-annotation.
@main
struct StampDrawingChecks {
    @MainActor static func main() throws {
        var brush = StampBrush()
        precondition(!brush.isErasing && brush.diameter == 14)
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
    }
}
