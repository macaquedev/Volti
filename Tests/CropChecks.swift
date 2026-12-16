import Foundation

@main
struct CropChecks {
    static func main() {
        let manual = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
        checkMarginZoom(manual: manual)
        var staged = PageAdjustments(crops: [0: manual, 2: PageCrop.full], angles: [1: 2.5], splits: [1: 0.6])
        staged.copyCrop(from: 0, count: 4)
        precondition(staged.crops == [0: manual, 2: manual, 3: manual])
        precondition(staged.angles == [1: 2.5])
        staged.uncropAll()
        precondition(staged.splits == [1: 0.6] && !staged.isCropped(1))
        staged.setAngle(-12, page: 2)
        staged.copyCrop(from: 2, count: 4)
        precondition(staged.angles.count == 4 && staged.angles.values.allSatisfy { $0 == -5 })
        staged.zoom(page: 0, from: PageCrop.full, factor: 2)
        precondition(staged.crops[0] == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        for step in 1...100 {
            staged.zoom(page: 0, from: manual, factor: CGFloat(step) / 7)
            let rect = staged.crops[0]!
            precondition(rect.width >= PageCrop.minimumSide && rect.height >= PageCrop.minimumSide)
            precondition(PageCrop.full.contains(rect))
        }
        print("Crop bounds, zoom, rotation, prior crop preservation and split retention passed")
    }

    private static func checkMarginZoom(manual: CGRect) {
        precondition(MarginZoom.dragged(from: 1, translation: 103, travel: 206) == 1.25)
        precondition(MarginZoom.dragged(from: 1.25, translation: 0, travel: 206) == 1.25)
        precondition(MarginZoom.dragged(from: 1.25, translation: -250, travel: 206) == 1)
        precondition(MarginZoom.dragged(from: 1.25, translation: 250, travel: 206) == 1.5)
        precondition(MarginZoom.fraction(1.25) == 0.5 && MarginZoom.fraction(.nan) == 0)

        var pages = PageAdjustments(rows: [
            PageCrop(scoreID: 1, page: 0, x: manual.minX, y: manual.minY, width: manual.width, height: manual.height),
            PageCrop(scoreID: 1, page: 1, x: 0, y: 0, width: 1, height: 1, angle: 2, split: 0.5),
        ])
        precondition(pages.visibleCrop(0, marginZoom: 1.5) == manual)
        precondition(pages.visibleCrop(2, marginZoom: 1) == PageCrop.full)
        let crop = pages.visibleCrop(2, marginZoom: 1.5)
        precondition(abs(crop.width - 2.0 / 3) < 1e-10 && crop.width == crop.height)
        precondition(crop.midX == 0.5 && crop.midY == 0.5)
        let halves = pages.regions(1, marginZoom: 1.5)
        precondition(halves.count == 2 && abs(halves[0].maxY - halves[1].minY) < 1e-10)
        let joined = halves[0].union(halves[1])
        precondition(joined.origin == crop.origin && abs(joined.width - crop.width) < 1e-10 && abs(joined.height - crop.height) < 1e-10)
        precondition(pages.crops == [0: manual] && pages.angles == [1: 2] && pages.splits == [1: 0.5])
        pages.splits[1] = PageAdjustments.splitRange.lowerBound
        let extreme = pages.regions(1, marginZoom: 1.5)
        precondition(extreme.count == 2 && extreme[0].minY == crop.minY && abs(extreme[1].maxY - crop.maxY) < 1e-10)
        precondition(pages.splits[1] == PageAdjustments.splitRange.lowerBound)
        pages.splits[0] = 0.15
        precondition(pages.regions(0, marginZoom: 1.5) == [manual])
        pages.reset(page: 0)
        precondition(pages.visibleCrop(0, marginZoom: 1.5) == crop && !pages.isCropped(0))
        print("Margin slider, centered zoom, manual precedence, uncrop, rotation and split retention passed")
    }
}
