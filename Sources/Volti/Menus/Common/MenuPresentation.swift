import Foundation

/// Secondary readers have their own sidebar. Search and Audio retain their
/// dedicated presentations, regardless of the primary reader's menu preferences.
enum MenuPresentation {
    case sidebar, floating, fullscreen

    static func style(for menu: ToolbarMenu?, splitView: Bool, fullscreenMenus: Bool,
                      secondary: Bool) -> Self {
        guard !secondary, !splitView, let menu else { return .sidebar }
        if menu == .tools { return .floating }
        guard menu.isSidebar else { return .sidebar }
        return fullscreenMenus ? .fullscreen : .floating
    }

    /// Keep the card below the title bar and within the keyboard-adjusted area.
    static func floatingSize(preferred: CGSize, available: CGSize, top: CGFloat, inset: CGFloat) -> CGSize {
        CGSize(width: min(preferred.width, max(0, available.width - inset * 2)),
               height: min(preferred.height, max(0, available.height - top - inset)))
    }
}
