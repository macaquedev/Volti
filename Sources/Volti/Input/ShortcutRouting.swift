import Foundation

extension AppModel {
    var readerKeyMode: ReaderKeyMode {
        guard !restoringLibrary, shell.sheet == nil, !shell.showingImporter else { return .blocked }
        if let editing = tabs.active?.annotations, editing.isEditing {
            guard !editing.showsDiscardPrompt, !editing.hiddenLayerWarning,
                  !editing.showsLayers, editing.brushEditorID == nil,
                  !shell.panels.isPresented, shell.menus.overlay == nil,
                  !settings.performanceMode else { return .blocked }
            return .annotation(turns: ShortcutStore.shared.allowsTurnsWhileEditing)
        }
        // A card owns Escape. Libraries still accepts Find over its parent menu.
        if let panel = shell.panels.panel, shell.panels.sharing == nil {
            if case .libraries = panel { return .card }
            return .blocked
        }
        return settings.performanceMode ? .performance : .reader
    }

    /// A keyboard command belongs to the frontmost surface. In particular,
    /// Find and Filters act on an open list without discarding its position.
    func performShortcut(_ action: ShortcutAction, inReader: ((ShortcutAction) -> Void)? = nil) {
        guard !restoringLibrary, action.isAvailable, shell.sheet == nil, !shell.showingImporter,
              !settings.performanceMode || action.allowedDuringPerformance else { return }
        // Tiled annotation borrows the sidebar without closing its library route.
        let hiddenSidebar = tabs.active?.annotations?.isEditing == true && shell.menu?.isSidebar == true
        if !hiddenSidebar, action == .search, shell.requestFind() { return }
        if action == .closeScore {
            perform(action)
            return
        }
        guard !shell.panels.isPresented, !shell.showsScoreOptions, !shell.showsDisplayOptions else { return }
        if !hiddenSidebar, let menu = shell.menu {
            switch (menu, action) {
            case (.scores, .setlists):
                shell.present(.libraries, keepingMenu: true)
            case (.scores, .filters):
                shell.present(.filters, keepingMenu: true)
            case (.setlists, .filters):
                guard let id = shell.setlistsMenu.path.last?.id, !shell.setlistsMenu.editingItems,
                      library.setlists.contains(where: { $0.id == id && !$0.isFolder }) else { return }
                shell.present(.setlistFilters, keepingMenu: true)
            case (.scores, .importScores), (.scores, .refresh):
                perform(action)
            default: break
            }
            return
        }
        switch action {
        case .nextPage, .previousPage, .partialTurns, .nextScore, .previousScore, .flagPage:
            if let inReader {
                inReader(action)
            } else if tabs.placeholder != nil, !shell.audioFlipLocked, action != .flagPage {
                let backwards = action == .previousPage || action == .previousScore
                if action == .nextScore || action == .previousScore {
                    tabs.advance(backwards ? .previous : .next)
                } else if settings.flipBetweenScores {
                    tabs.turnPlaceholder(backwards ? .previous : .next)
                }
            }
        case .filters: break
        default:
            guard tabs.active?.annotations?.isEditing != true else { return }
            perform(action)
        }
    }
}
