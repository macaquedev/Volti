import Foundation

struct SpreadGeometry: Equatable {
    var content: CGSize
    var frames: [CGRect]
    var offset: CGPoint
    var scrollsVertically: Bool
    var divider: CGFloat? = nil
    var indicatorPoint: CGPoint? = nil

    /// Gesture locations are local to the unzoomed slot. Clip like the image
    /// mask, then normalize against the whole slot, including the hidden half.
    func visibleUnitPoint(_ point: CGPoint, on index: Int) -> CGPoint? {
        let frame = frames[index]
        guard !frame.isEmpty, visibleBounds(of: frame, on: index).contains(point) else { return nil }
        return CGPoint(x: point.x / frame.width, y: point.y / frame.height)
    }

    /// Clip a slot or marker to its sheet, returning bounds local to that view.
    /// At a half turn the incoming page covers the top of the current one.
    func visibleBounds(of view: CGRect, on index: Int) -> CGRect {
        var paper = frames[index]
        if let divider {
            let top = index == 0 ? max(paper.minY, divider) : paper.minY
            let bottom = index == 0 ? paper.maxY : min(paper.maxY, divider)
            paper = CGRect(x: paper.minX, y: top, width: paper.width, height: max(0, bottom - top))
        }
        if paper.contains(view) { return CGRect(origin: .zero, size: view.size) }
        let visible = paper.intersection(view)
        return visible.isEmpty ? .zero : visible.offsetBy(dx: -view.minX, dy: -view.minY)
    }
}

/// The divider is anchored to the outgoing sheet, independently of the toolbar.
/// A manual position is stored as a fraction so it survives a change in size.
struct HalfTurnGuide {
    static let thickness: CGFloat = 4
    static let tabHeight: CGFloat = 20

    let pageHeight: CGFloat
    let visibleHeight: CGFloat

    private var limit: CGFloat { max(0, min(pageHeight, visibleHeight - Self.tabHeight - 10)) }

    func position(for fraction: CGFloat?) -> CGFloat {
        if let fraction, fraction.isFinite, fraction > 0 {
            return min(limit, (pageHeight * fraction).rounded())
        }
        // Default guide aligns to the four-point grid just below mid-page.
        let step = Self.thickness
        return min(limit, ((pageHeight / 2 / step).rounded() + 2) * step)
    }

    func fraction(at y: CGFloat) -> CGFloat? {
        // Dragging off the top restores the default for this page.
        guard y > 0, limit > 0, y.isFinite else { return nil }
        return min(limit, y) / pageHeight
    }
}

enum ScrollAnchor { case top, bottom }

struct SpreadLayout {
    static let landscapeScrollTopPad: CGFloat = 32
    static let landscapeScrollBottomPad: CGFloat = 25.5

    let container: CGSize
    let options: ViewingOptions
    let isHalfStep: Bool
    /// The full window. Showing the title bar moves the sheet down without rescaling it.
    var viewport: CGSize? = nil
    var fitBelowControls = false
    var annotationTopClearance: CGFloat = 0

    var isLandscape: Bool { (viewport ?? container).width > (viewport ?? container).height }
    var usesTwoUp: Bool { isLandscape && options.twoUp }
    var usesHalfPage: Bool { !isLandscape && options.halfPageTurns }
    var scrollsLandscape: Bool { isLandscape && options.landscapeScroll && !usesTwoUp }
    var scrollsPortrait: Bool { !isLandscape && !usesHalfPage && options.displayMode != .standard }
    var scrollsPages: Bool { scrollsLandscape || scrollsPortrait }

    /// In portrait, the title bar may push the bottom of a fitting page out
    /// of view. The excess stays pannable but must not consume a turn.
    func scrollsBeforeTurning(contentHeight: CGFloat, zoomed: Bool) -> Bool {
        scrollsPages && (isLandscape || zoomed || contentHeight > (viewport ?? container).height + 1)
    }

    func rules(pageCount: Int) -> PagingRules {
        PagingRules(pageCount: pageCount, isTwoUp: usesTwoUp, isHalfPage: usesHalfPage, pageAdvance: options.pageAdvance)
    }

    enum Turn: Equatable {
        case scroll(ScrollAnchor)
        case page(ReadingPosition, anchor: ScrollAnchor)
        case flip
    }

    /// Resolve from the outgoing sheet. An incoming page may have a very
    /// different height, but preparation and presentation must agree on its anchor.
    func turn(_ direction: TurnDirection, from position: ReadingPosition, pageCount: Int,
              contentHeight: CGFloat, zoomed: Bool, atEdge: Bool) -> Turn {
        let scrolls = scrollsBeforeTurning(contentHeight: contentHeight, zoomed: zoomed)
        if scrolls && !atEdge { return .scroll(direction == .next ? .bottom : .top) }
        let rules = rules(pageCount: pageCount)
        let target = direction == .next ? rules.next(after: position) : rules.previous(before: position)
        guard let target else { return .flip }
        return .page(target, anchor: scrolls && direction == .previous ? .bottom : .top)
    }

    func geometry(for position: ReadingPosition, pageCount: Int, anchor: ScrollAnchor = .top,
                  aspect: (Int) -> CGFloat, guide: (Int) -> CGFloat?) -> (pages: [Int], geometry: SpreadGeometry) {
        let paging = rules(pageCount: pageCount)
        let pages = paging.spreadPages(at: position)
        var sheet = geometry(aspects: pages.map(aspect), anchor: anchor,
                             dividerFraction: position.half ? guide(position.page) : nil)
        // Preview only a real upcoming half turn. A divider would also clip the page.
        if options.showTurnIndicators && paging.next(after: position)?.half == true {
            let y = guidePosition(height: sheet.frames[0].height, fraction: guide(position.page))
            sheet.indicatorPoint = CGPoint(x: sheet.offset.x + container.width - 18, y: y)
        }
        return (pages, sheet)
    }

    private func guidePosition(height: CGFloat, fraction: CGFloat?) -> CGFloat {
        HalfTurnGuide(pageHeight: height, visibleHeight: container.height).position(for: fraction)
    }

    func geometry(aspects: [CGFloat], anchor: ScrollAnchor = .top, dividerFraction: CGFloat? = nil) -> SpreadGeometry {
        if usesTwoUp { return twoUpGeometry(aspects) }
        if usesHalfPage && isHalfStep && aspects.count == 2 { return halfPageGeometry(aspects, dividerFraction) }
        return singleGeometry(aspects[0], anchor: anchor)
    }

    private func twoUpGeometry(_ aspects: [CGFloat]) -> SpreadGeometry {
        let available = max(0, container.height - Self.landscapeScrollTopPad)
        let slot = CGSize(width: container.width / 2, height: available)
        var frames: [CGRect] = []
        for (index, aspect) in aspects.enumerated() {
            let size = pageSize(in: slot, aspect: aspect)
            let x = index == 0 ? slot.width - size.width : slot.width
            frames.append(CGRect(x: x, y: Self.landscapeScrollTopPad, width: size.width, height: size.height))
        }
        return centeredPair(frames)
    }

    private func halfPageGeometry(_ aspects: [CGFloat], _ fraction: CGFloat?) -> SpreadGeometry {
        // Use the same page rectangles as a normal turn, even with the title bar visible.
        let sizes = aspects.map { portraitSize(aspect: $0) }
        let content = CGSize(width: max(container.width, sizes[0].width, sizes[1].width),
                             height: max(container.height, sizes[0].height, sizes[1].height))
        let frames = sizes.map { CGRect(x: (content.width - $0.width) / 2, y: 0, width: $0.width, height: $0.height) }
        return SpreadGeometry(content: content, frames: frames, offset: centeringOffset(content),
                              scrollsVertically: false, divider: guidePosition(height: sizes[0].height, fraction: fraction))
    }

    private func pageSize(in box: CGSize, aspect: CGFloat) -> CGSize {
        let bounds = options.displayMode == .standard ? box.fittingPage(aspect: 0.75) : box
        return bounds.fittingPage(aspect: aspect)
    }

    private func singleGeometry(_ aspect: CGFloat, anchor: ScrollAnchor) -> SpreadGeometry {
        if scrollsLandscape {
            let size = CGSize(width: container.width, height: container.width / aspect)
            let padded = Self.landscapeScrollTopPad + size.height + Self.landscapeScrollBottomPad
            let content = CGSize(width: container.width, height: max(padded, container.height))
            let frame = CGRect(x: 0, y: Self.landscapeScrollTopPad, width: size.width, height: size.height)
            let offset = CGPoint(x: 0, y: anchor == .bottom ? max(0, content.height - container.height) : 0)
            return SpreadGeometry(content: content, frames: [frame], offset: offset, scrollsVertically: true)
        }
        if !isLandscape {
            var result = centeredSingle(portraitSize(aspect: aspect))
            result.scrollsVertically = scrollsPortrait
            if scrollsPortrait && anchor == .bottom { result.offset.y = result.content.height - container.height }
            return result
        }
        return centeredSingle(container.fittingPage(aspect: aspect))
    }

    private func portraitSize(aspect: CGFloat) -> CGSize {
        if fitBelowControls { return container.fittingPage(aspect: aspect) }
        let window = viewport ?? container
        let fullHeightWidth = (window.height * 0.75).rounded(.down)
        let standardWidth = min(window.width, fullHeightWidth)
        let sheet = AnnotationSpace.sheet
        let canvasWidth = options.displayMode == .standard ? standardWidth : fullHeightWidth
        let width = options.displayMode == .bestFit ? window.width : canvasWidth
        let box = CGSize(width: width, height: canvasWidth * sheet.height / sheet.width)
        return box.fittingPage(aspect: aspect)
    }

    private func centeredSingle(_ size: CGSize) -> SpreadGeometry {
        let content = CGSize(width: max(container.width, size.width), height: max(container.height, size.height))
        // Entry keeps the reading position. After an annotation turn, use space
        // below the toolbar only if the whole sheet fits without rescaling.
        let clearance = size.height + annotationTopClearance <= container.height ? annotationTopClearance : 0
        let top = isLandscape ? (content.height - size.height) / 2 : clearance
        let frame = CGRect(x: (content.width - size.width) / 2, y: top, width: size.width, height: size.height)
        return SpreadGeometry(content: content, frames: [frame], offset: centeringOffset(content), scrollsVertically: false)
    }

    private func centeredPair(_ frames: [CGRect]) -> SpreadGeometry {
        let union = frames.reduce(CGRect.null) { $0.union($1) }
        let content = CGSize(width: max(container.width, union.width), height: max(container.height, union.height))
        let delta = centeringOffset(content)
        return SpreadGeometry(
            content: content, frames: frames.map { $0.offsetBy(dx: delta.x, dy: delta.y) },
            offset: delta, scrollsVertically: false)
    }

    private func centeringOffset(_ content: CGSize) -> CGPoint {
        CGPoint(x: (content.width - container.width) / 2, y: isLandscape ? (content.height - container.height) / 2 : 0)
    }
}
