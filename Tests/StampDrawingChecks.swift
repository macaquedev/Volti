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
        let second = palette.storePNG(Data([128]))!
        palette.moveToFront(second)
        precondition(palette.ids == [second, id])
        palette.remove([id])
        let reopened = CustomStamps(directory: folder)
        precondition(reopened.ids == [second])
        let artwork = try Data(contentsOf: reopened.imageURL(for: id))
        precondition(artwork == image, "Removing a palette item erased artwork used by a saved mark")

        // Make index replacement fail after writing a new PNG.
        let index = folder.appendingPathComponent("index.json")
        try fm.removeItem(at: index)
        try fm.createDirectory(at: index, withIntermediateDirectories: false)
        let before = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        precondition(reopened.storePNG(Data([64])) == nil)
        let after = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        precondition(before == after && reopened.ids == [second])
        print("PASS: placed stamp artwork survives palette deletion, failed index replacement rolls back")
    }
}
