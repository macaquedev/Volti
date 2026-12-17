import Foundation

@main
struct CropChecks {
    static func main() {
        let manual = CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
        checkMarginZoom(manual: manual)
        checkViewport()
        checkPinch()
        checkOffPage()
        checkFit()
        var staged = PageAdjustments(crops: [0: manual, 2: PageCrop.full], angles: [1: 2.5], splits: [1: 0.6])
        staged.copyCrop(from: 0, count: 4)
        precondition(staged.crops == [0: manual, 2: manual, 3: manual])
        precondition(staged.angles == [1: 2.5])
        staged.uncropAll()
        precondition(staged.splits == [1: 0.6] && !staged.isCropped(1))
        staged.setAngle(-12, page: 2)
        staged.copyCrop(from: 2, count: 4)
        precondition(staged.angles.count == 4 && staged.angles.values.allSatisfy { $0 == -12 })
        staged.setAngle(-27, page: 2)
        staged.setAngle(28, page: 3)
        precondition(staged.angles[2] == -20 && staged.angles[3] == 20)
        staged.zoom(page: 0, from: PageCrop.full, factor: 2)
        precondition(staged.crops[0] == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        for step in 1...100 {
            staged.zoom(page: 0, from: manual, factor: CGFloat(step) / 7)
            let rect = staged.crops[0]!
            precondition(rect.width >= PageCrop.minimumSide && rect.height >= PageCrop.minimumSide)
            precondition(min(rect.width, rect.height) <= 2)
            close(rect.midX, manual.midX)
            close(rect.midY, manual.midY)
            close(rect.width / rect.height, manual.width / manual.height)
        }
        print("Crop bounds, zoom, rotation, prior crop preservation and split retention passed")
    }

    private static func close(_ actual: CGFloat, _ expected: CGFloat, within tolerance: CGFloat = 1e-7) {
        precondition(abs(actual - expected) <= tolerance, "expected \(expected), got \(actual)")
    }

    private static let letter: CGFloat = 612.0 / 792
    private static let layout = CropViewport(screen: CGSize(width: 1024, height: 1366))

    private static func checkPinch() {
        // Initial and final separation in iPad points, scale fitted to staff lines.
        let samples: [(CGFloat, CGFloat, CGFloat)] = [
            (380, 600, 1.54668), (520, 828, 1.56859), (828, 380, 0.46377), (380, 828, 2.13429)
        ]
        for (start, end, expected) in samples {
            var pinch = CropPinch(start: start)
            precondition(pinch.scale(at: start + 7) == nil && pinch.scale(at: start - 7) == nil)
            let threshold = start + (end > start ? 8 : -8)
            close(pinch.scale(at: threshold)!, 1)
            close(pinch.scale(at: end)!, expected, within: 0.0005)
            close(pinch.scale(at: start)!, start / threshold)
            var coarse = CropPinch(start: start)
            close(coarse.scale(at: end)!, expected, within: 0.0005)
        }
    }

    private static func checkViewport() {
        let window = layout.window
        close(window.minX, 71, within: 0.5)
        close(window.maxX, 953, within: 0.5)
        close(window.minY, 110)
        close(window.maxY, 1263)
        close(window.minY + layout.landscapeHeight, 751)
        let reset = layout.reset(aspect: letter)
        let sheet = PageCrop.paper(in: window, showing: reset)
        close(sheet.width / sheet.height, letter)
        close(sheet.minY, window.minY)
        let changes = CGSize(width: 73, height: 48)
        let after = PageCrop.moved(reset, by: changes, in: window.size)
        let moved = PageCrop.paper(in: window, showing: after)
        close(moved.minX, 144, within: 0.5)
        close(moved.minY, 158)
        for distance: CGFloat in [1.5, -1.5, 8, -8] {
            let nudge = CGSize(width: distance, height: -distance)
            let shifted = PageCrop.moved(after, by: nudge, in: window.size)
            let result = PageCrop.paper(in: window, showing: shifted)
            close(result.minX - moved.minX, distance)
            close(result.minY - moved.minY, -distance)
        }
        let anchor = CGPoint(x: 0.2, y: 0.95)
        var state = PageAdjustments()
        state.zoom(page: 0, from: after, factor: 2.5, anchor: anchor)
        let scaled = state.crops[0]!
        close(scaled.minX + scaled.width * anchor.x, after.minX + after.width * anchor.x)
        close(scaled.minY + scaled.height * anchor.y, after.minY + after.height * anchor.y)
        // A prior pan survives a pinch at any finger location, including
        // after automatic fitting. Measure the same paper point in both frames.
        let fit = layout.automatic(content: CGRect(x: 0.06, y: 0.11, width: 0.86, height: 0.79), aspect: letter)
        let pan = CGSize(width: 108, height: 108)
        let movedFit = PageCrop.moved(fit, by: pan, in: window.size)
        close(layout.pinchAnchor(in: reset, aspect: letter).y, 0.5)
        for (page, start) in [fit, movedFit].enumerated() {
            let anchor = layout.pinchAnchor(in: start, aspect: letter)
            var pinch = CropPinch(start: 380)
            state.zoom(page: page, from: start, factor: pinch.scale(at: 828)!, anchor: anchor)
            let result = layout.pinchAnchor(in: state.crops[page]!, aspect: letter)
            close(result.x, anchor.x)
            close(result.y, anchor.y)
        }
        let zoomed = PageCrop.paper(in: window, showing: state.crops[0]!)
        let panned = PageCrop.paper(in: window, showing: state.crops[1]!)
        close(panned.minX - zoomed.minX, pan.width)
        close(panned.minY - zoomed.minY, pan.height)
        close(CropViewport.rulerAngle(from: 0, translation: 171, settled: false), -1.71)
        close(CropViewport.rulerAngle(from: -4.5, translation: 91, settled: true), -5.4)
        close(CropViewport.rulerAngle(from: -5.4, translation: -182, settled: true), -3.6)
        close(CropViewport.rulerMarker(angle: -4.1, width: 842), 831)
        for width: CGFloat in [360, 842] {
            for angle in [-20, -4.1, -1.73, 0, 1.73, 4.1, 20] {
                let marker = CropViewport.rulerMarker(angle: angle, width: width)
                close(CropViewport.rulerAngle(from: 0, translation: marker - width / 2, settled: false), angle)
            }
        }
        print("Fixed portrait viewport, landscape guide, drag, keyboard nudge, pinch anchor and ruler passed")
    }

    private static func checkOffPage() {
        let row = PageCrop(scoreID: 2, page: 0, x: -0.045, y: 0.87, width: 0.2, height: 0.24, angle: -4, split: 0.5)
        var state = PageAdjustments(rows: [row])
        precondition(state.regions(0, marginZoom: 1.5) == [row.rect])
        let output = CGRect(x: 0, y: 0, width: 200, height: 240)
        let paper = PageCrop.paper(in: output, showing: row.rect)
        close(paper.minX, 45)
        close(paper.maxY, 130)
        // Reader marker and ink positions must match the rotated drawing transform,
        // even with white space along the left and bottom edges.
        let frame = PageFrame(physical: 0, region: row.rect, angle: row.angle, aspect: 1, isSplit: false)
        let marker = frame.viewPoint(x: 0.1, y: 0.91)
        let radians = row.angle * .pi / 180
        close(marker.x * output.width, paper.midX - 400 * cos(radians) - 410 * sin(radians))
        close(marker.y * output.height, paper.midY - 400 * sin(radians) + 410 * cos(radians))
        state.uncrop(0)
        precondition(state.splits == [0: 0.5] && !state.isCropped(0))
        precondition(state.regions(0, marginZoom: 1).count == 2)
        print("Off-paper padding, rotation alignment, persisted geometry and legacy splits passed")
    }

    private static func checkFit() {
        // Interior rows can expand either side beyond the first and last ink.
        let sample: [UInt8] = [255, 174, 175, 255, 0, 255, 255, 0, 255, 255, 0, 255]
        precondition(CropViewport.contentBounds(sample, width: 4, height: 3) == PageCrop.full)
        precondition(CropViewport.contentBounds(sample, width: 4, height: 1)
                     == CGRect(x: 0.25, y: 0, width: 0.25, height: 1))
        precondition(CropViewport.contentBounds(sample, width: 4, height: 4) == nil)
        var pixels = [UInt8](repeating: 255, count: 612 * 792)
        func fit() -> CGRect? {
            CropViewport.contentBounds(pixels, width: 612, height: 792).map {
                PageCrop.paper(in: layout.window, showing: layout.automatic(content: $0, aspect: letter))
            }
        }
        precondition(fit() == nil)
        // Letter page with only a 135pt-wide footer.
        pixels[722 * 612 + 40] = 60
        pixels[731 * 612 + 174] = 60
        let sparse = fit()!
        close(sparse.minX + 40 * sparse.width / 612, 102, within: 4)
        close(sparse.minY + 727 * sparse.height / 792, 345, within: 14)
        precondition(sparse.maxY < layout.window.maxY)
        // Add staff lines from y=88 to y=788, near the foot of the sheet.
        pixels[88 * 612 + 43] = 0
        pixels[788 * 612 + 568] = 0
        let filled = fit()!
        close(filled.minX + 43 * filled.width / 612, 87, within: 4)
        close(filled.minY + 88 * filled.height / 792, 118, within: 2)
        close(filled.minY + 788 * filled.height / 792, 1255, within: 3)
        close(filled.width / filled.height, letter)
        print("Blank page, footer-only fit and full staff fit passed")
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
