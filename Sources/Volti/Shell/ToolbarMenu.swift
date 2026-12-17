import Foundation

enum ToolbarMenu: Hashable {
    case scores, bookmarks, setlists, search, audio, tools

    var isSidebar: Bool {
        switch self {
        case .scores, .bookmarks, .setlists: true
        case .search, .audio, .tools: false
        }
    }
}

enum SidebarLayout {
    static let widths: ClosedRange<CGFloat> = 320...500
    static let standard: CGFloat = 420

    static func width(_ proposed: CGFloat) -> CGFloat {
        min(widths.upperBound, max(widths.lowerBound, proposed))
    }

    static func fits(width: CGFloat, in window: CGFloat) -> Bool {
        window - width >= 600
    }
}

/// A docked library remains in place while a transient menu is open.
struct ToolbarPresentation {
    private(set) var sidebar: ToolbarMenu?
    private(set) var overlay: ToolbarMenu?
    private var lastLeft: ToolbarMenu = .scores
    private var lastRight: ToolbarMenu = .tools
    var active: ToolbarMenu? { overlay ?? sidebar }
    var statusSurface: ToolbarMenu? { overlay == .audio ? sidebar : active }

    /// During annotation only Layers uses the sidebar's appearance. A tool
    /// palette follows the light annotation bar, even in a dark library.
    func statusSurface(annotating: Bool, tiledLayers: Bool) -> ToolbarMenu? {
        if annotating, !tiledLayers, statusSurface?.isSidebar == true { return nil }
        return statusSurface
    }

    // Measured on iPad in portrait. y=224pt opens the menu and y=226pt turns.
    private static let topCornerHeight: CGFloat = 225

    /// Corners follow the physical toolbar sides even in right-to-left scores.
    func topCorner(at point: CGPoint, in bounds: CGRect, enabled: Bool, blocked: Bool) -> ToolbarMenu? {
        guard enabled, !blocked, active == nil, bounds.contains(point),
              point.y < bounds.minY + Self.topCornerHeight else { return nil }
        // The shortcut areas are symmetric even though the page-turn zones differ.
        let width = bounds.width * TapZone.leftEdge
        if point.x < bounds.minX + width { return lastLeft }
        if point.x > bounds.maxX - width { return lastRight }
        return nil
    }

    mutating func show(_ menu: ToolbarMenu?, docked: Bool) {
        if let menu, menu.isSidebar {
            lastLeft = menu
            sidebar = menu
            overlay = nil
        } else {
            if !docked || (menu == nil && overlay == nil) { sidebar = nil }
            if let menu { lastRight = menu }
            overlay = menu
        }
    }

    mutating func dismissForReading(docked: Bool) {
        overlay = nil
        if !docked { sidebar = nil }
    }
}
