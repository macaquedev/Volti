import Foundation

struct SpreadGeometry: Equatable {
    var content: CGSize
    var frames: [CGRect]
    var offset: CGPoint
    var scrollsVertically: Bool
    var divider: CGFloat? = nil
}

enum ScrollAnchor { case top, bottom }

struct SpreadLayout {
    static let portraitSideMargin: CGFloat = 3
    static let landscapeScrollTopPad: CGFloat = 32
    static let landscapeScrollBottomPad: CGFloat = 25.5

    let container: CGSize
    let options: ViewingOptions
    let isHalfStep: Bool

    var isLandscape: Bool { container.width > container.height }
    var usesTwoUp: Bool { isLandscape && options.twoUp }
    var usesHalfPage: Bool { !isLandscape && options.halfPageTurns }
    var scrollsLandscape: Bool { isLandscape && options.landscapeScroll && !usesTwoUp }
    var scrollsPortrait: Bool { !isLandscape && !usesHalfPage && options.displayMode != .standard }
    var scrollsPages: Bool { scrollsLandscape || scrollsPortrait }

    func rules(pageCount: Int) -> PagingRules {
        PagingRules(pageCount: pageCount, isTwoUp: usesTwoUp, isHalfPage: usesHalfPage, pageAdvance: options.pageAdvance)
    }

    func geometry(aspects: [CGFloat], anchor: ScrollAnchor = .top) -> SpreadGeometry {
        if usesTwoUp { return twoUpGeometry(aspects) }
        if usesHalfPage { return halfPageGeometry(aspects) }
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

    private func halfPageGeometry(_ aspects: [CGFloat]) -> SpreadGeometry {
        let box = CGSize(width: container.width - 2 * Self.portraitSideMargin, height: container.height)
        let frames = aspects.map { aspect -> CGRect in
            let size = pageSize(in: box, aspect: aspect)
            return CGRect(origin: CGPoint(x: (container.width - size.width) / 2, y: 0), size: size)
        }
        let divider = isHalfStep && frames.count > 1 ? frames[0].midY : nil
        return SpreadGeometry(content: container, frames: frames, offset: .zero, scrollsVertically: false, divider: divider)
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
        if scrollsPortrait {
            let fitted = container.width - 2 * Self.portraitSideMargin
            let width = options.displayMode == .zoomed && aspect < 1 ? max(fitted, container.height * aspect) : fitted
            let size = CGSize(width: width, height: width / aspect)
            let content = CGSize(width: max(width, container.width), height: max(size.height, container.height))
            let frame = CGRect(origin: CGPoint(x: (content.width - width) / 2, y: 0), size: size)
            let offset = CGPoint(x: (content.width - container.width) / 2,
                                 y: anchor == .bottom ? max(0, content.height - container.height) : 0)
            return SpreadGeometry(content: content, frames: [frame], offset: offset, scrollsVertically: true)
        }
        if !isLandscape {
            let box = CGSize(width: container.width - 2 * Self.portraitSideMargin, height: container.height)
            return centeredSingle(pageSize(in: box, aspect: aspect))
        }
        return centeredSingle(container.fittingPage(aspect: aspect))
    }

    private func centeredSingle(_ size: CGSize) -> SpreadGeometry {
        let content = CGSize(width: max(container.width, size.width), height: max(container.height, size.height))
        let top = isLandscape ? (content.height - size.height) / 2 : 0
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
