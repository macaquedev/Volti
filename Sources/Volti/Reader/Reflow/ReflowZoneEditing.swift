import Foundation

/// Stored rectangles use fractions of the page. Handle distances and touch
/// targets use screen points so they stay usable across different paper sizes.
enum ReflowZoneEditing {
    static let initial = CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2)

    /// The editor starts at 40–60% of the window height below the page origin.
    /// Convert once, so moving or reopening a zone always tracks the printed music.
    /// Use the page itself for a short sheet where the window's band would spill over.
    static func newZone(pageHeight: CGFloat, windowHeight: CGFloat) -> CGRect {
        guard pageHeight > 0, windowHeight > 0, windowHeight * initial.maxY <= pageHeight else { return initial }
        return frame(initial, in: CGSize(width: 1, height: windowHeight / pageHeight))
    }

    /// Distance from the bottom alignment, retained through page changes.
    /// Clamp the previous position first if the window has shrunk since the drag.
    static func toolbarOffset(_ offset: CGFloat, by delta: CGFloat, height: CGFloat) -> CGFloat {
        let top = min(0, 44 - height)
        let start = min(0, max(top, offset))
        return min(0, max(top, start + delta))
    }

    enum Handle: CaseIterable {
        case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight, split

        func point(in rect: CGRect) -> CGPoint {
            switch self {
            case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
            case .top: CGPoint(x: rect.midX, y: rect.minY)
            case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
            case .left: CGPoint(x: rect.minX, y: rect.midY)
            case .right: CGPoint(x: rect.maxX, y: rect.midY)
            case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
            case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
            case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
            case .split: CGPoint(x: rect.minX + min(44, rect.width / 4), y: rect.minY)
            }
        }
    }

    static func frame(_ rect: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
               width: rect.width * size.width, height: rect.height * size.height)
    }

    static func handle(at point: CGPoint, in rect: CGRect) -> Handle? {
        var nearest: Handle?
        var distance: CGFloat = 22
        for handle in Handle.allCases {
            let target = handle.point(in: rect)
            let d = hypot(point.x - target.x, point.y - target.y)
            if d < distance {
                distance = d
                nearest = handle
            }
        }
        return nearest
    }

    static func split(_ rect: CGRect, in size: CGSize) -> [CGRect]? {
        guard size.height > 0, rect.height * size.height >= 44 else { return nil }
        // The selected upper zone ends 1pt above the midpoint. The lower
        // zone starts 4pt below it, keeping both original outside edges.
        let topEnd = rect.midY - 1 / size.height
        let bottomStart = rect.midY + 4 / size.height
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: topEnd - rect.minY),
            CGRect(x: rect.minX, y: bottomStart, width: rect.width, height: rect.maxY - bottomStart),
        ]
    }

    static func drag(_ rect: CGRect, handle: Handle?, by translation: CGSize, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let dx = translation.width / size.width
        let dy = translation.height / size.height
        guard let handle else {
            return CGRect(x: max(0, min(1 - rect.width, rect.minX + dx)),
                          y: max(0, min(1 - rect.height, rect.minY + dy)),
                          width: rect.width, height: rect.height)
        }
        var x = rect.minX, y = rect.minY, right = rect.maxX, bottom = rect.maxY
        let minWidth = min(22 / size.width, rect.width)
        let minHeight = min(22 / size.height, rect.height)
        switch handle {
        case .topLeft, .left, .bottomLeft: x = max(0, min(right - minWidth, x + dx))
        case .topRight, .right, .bottomRight: right = min(1, max(x + minWidth, right + dx))
        default: break
        }
        switch handle {
        case .topLeft, .top, .topRight: y = max(0, min(bottom - minHeight, y + dy))
        case .bottomLeft, .bottom, .bottomRight: bottom = min(1, max(y + minHeight, bottom + dy))
        default: break
        }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    /// Reinsert only the edited zone so other zones keep their relative order.
    static func insert(_ zone: CGRect, into zones: inout [CGRect]) -> Int {
        let index = zones.firstIndex { ($0.minY, $0.minX) > (zone.minY, zone.minX) } ?? zones.count
        zones.insert(zone, at: index)
        return index
    }
}
