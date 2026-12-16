import Foundation

@main
struct CropChecks {
    static func main() {
        let manual = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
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
}
