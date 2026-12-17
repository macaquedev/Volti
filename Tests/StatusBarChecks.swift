import Foundation

@main
enum StatusBarChecks {
    @MainActor static func main() {
        checkSidebar()
        checkDockedStatus()
        checkMenuPresentations()
        checkTopCorners()
        var panelScheme: ColorScheme?
        var systemScheme: ColorScheme?
        func scheme(_ menu: ToolbarMenu? = nil, panel: ShellPanel? = nil, sharing: Bool = false,
                    displaying: Bool = false, annotations: AnnotationModel? = nil) -> ColorScheme? {
            Theme.statusBarScheme(panelScheme: panelScheme, menu: menu, panel: panel, sharing: sharing,
                                  displayOptions: displaying, annotations: annotations, systemScheme: systemScheme)
        }

        precondition(scheme(.scores) == nil && scheme(.tools) == nil && scheme(sharing: true) == nil)
        precondition(scheme(panel: .settings(.root)) == nil && scheme(.audio) == .light)
        precondition(ShellPanel.reflow.id == "reflow" && ShellPanel.reflow.isPageEditor && ShellPanel.reflow.dimsBackdrop)
        precondition(scheme(panel: .reflow) == .light)
        for panels in [ColorScheme.dark, .light] {
            panelScheme = nil
            systemScheme = panels
            precondition(scheme(panel: .settings(.root)) == panels)
            precondition(scheme(.tools, panel: .settings(.root)) == panels)
            precondition(scheme(.scores) == nil && scheme() == .light)
            precondition(scheme(.search) == panels)
            // System dark after Tools closes must not inherit the light reader's clock.
            for panel in [ShellPanel.backups, .libraries, .services, .filters, .metadata(scoreIDs: [1], tab: .properties),
                          .tool(.notes), .tool(.dashboard)] {
                precondition(scheme(panel: panel) == panels)
                precondition(scheme(.tools, panel: panel) == panels)
            }
            precondition(scheme(sharing: true) == panels)
            precondition(scheme(annotations: .init(showsLayers: true)) == panels)
            systemScheme = panels == .dark ? .light : .dark
            panelScheme = panels
            Theme.overlayScheme = panels == .dark ? .light : .dark
            Theme.annotationBarScheme = Theme.overlayScheme
            // The reader stays white even if the Interface or panel preference is dark.
            precondition(scheme() == .light && scheme(.audio) == .light)
            precondition(scheme(panel: .tool(.piano)) == .light && scheme(panel: .tool(.record)) == .light)
            for menu in [ToolbarMenu.scores, .setlists, .bookmarks, .search, .tools] {
                precondition(scheme(menu) == panels)
            }
            precondition(scheme(panel: .services) == panels)
            let buttonEditor = ShellPanel.editButton(PageButton(id: 7))
            precondition(buttonEditor.id == "editButton-7" && buttonEditor.isPageEditor)
            precondition(scheme(panel: buttonEditor) == panels)
            precondition(scheme(.scores, panel: .reflow) == .light)
            precondition(scheme(panel: .reflow, displaying: true) == Theme.overlayScheme)
            for editor in [ToolPanel.buttons, .links, .rearrange, .crop] {
                precondition(ShellPanel.tool(editor).isPageEditor && scheme(panel: .tool(editor)) == .dark)
            }
            for card in [ToolPanel.templates, .scan] {
                precondition(!ShellPanel.tool(card).isPageEditor)
                precondition(scheme(panel: .tool(card)) == panels)
            }
            precondition(scheme(sharing: true) == panels)
            precondition(scheme(panel: .tool(.record), sharing: true) == panels)
            precondition(scheme(panel: .settings(.root)) == panels)
            precondition(scheme(.scores, panel: .metadata(scoreIDs: [1], tab: .properties)) == panels)
            precondition(scheme(.audio, panel: .backups) == panels)
            precondition(scheme(.tools, displaying: true) == Theme.overlayScheme)
            var edits = AnnotationModel()
            precondition(scheme(annotations: edits) == Theme.annotationBarScheme)
            edits.barAtBottom = true
            precondition(scheme(annotations: edits) == .light)
            edits.showsLayers = true
            precondition(scheme(annotations: edits) == panels)
            edits.isEditing = false
            precondition(scheme(annotations: edits) == .light)
        }
        print("PASS: status appearance across reader, tools, menus, stacked panels, layers and display options")
    }

    @MainActor static func checkDockedStatus() {
        var menus = ToolbarPresentation()
        func needsBacking(_ scheme: ColorScheme, dimmed: Bool = false, docked: Bool = true,
                          panel: ShellPanel? = nil, sharing: Bool = false, displayOptions: Bool = false) -> Bool {
            Theme.needsStatusBackdrop(scheme: scheme, menu: menus.statusSurface, docked: docked,
                                      dimmed: dimmed, panel: panel, sharing: sharing, displayOptions: displayOptions)
        }
        let size = CGSize(width: 604, height: 1334)
        precondition(ViewingOptions.fitsBelowControls(bestFit: true, halfPageTurns: false, in: size))
        precondition(!ViewingOptions.fitsBelowControls(bestFit: true, halfPageTurns: true, in: size))
        precondition(!ViewingOptions.fitsBelowControls(bestFit: false, halfPageTurns: false, in: size))
        precondition(!ViewingOptions.fitsBelowControls(bestFit: true, halfPageTurns: false,
                                                       in: CGSize(width: 1210, height: 750)))
        precondition(!needsBacking(.dark))
        for sidebar in [ToolbarMenu.scores, .bookmarks, .setlists] {
            menus.show(sidebar, docked: true)
            precondition(menus.statusSurface(annotating: false, tiledLayers: false) == sidebar)
            precondition(menus.statusSurface(annotating: true, tiledLayers: true) == sidebar)
            precondition(menus.statusSurface(annotating: true, tiledLayers: false) == nil)
            precondition(needsBacking(.dark) && !needsBacking(.light))
            precondition(!needsBacking(.dark, docked: false) && !needsBacking(.dark, dimmed: true))
            precondition(!needsBacking(.dark, panel: .services) && !needsBacking(.dark, panel: .settings(.root)))
            precondition(!needsBacking(.dark, sharing: true) && !needsBacking(.dark, displayOptions: true))
            precondition(needsBacking(.dark, panel: .tool(.piano)) && needsBacking(.dark, panel: .tool(.record)))
            menus.show(.audio, docked: true)
            precondition(needsBacking(.dark) && !needsBacking(.light))
            menus.show(.tools, docked: true)
            precondition(!needsBacking(.dark))
        }
        menus.show(.search, docked: false)
        precondition(needsBacking(.dark, docked: false) && needsBacking(.dark, dimmed: true))
        precondition(!needsBacking(.light) && !needsBacking(.dark, panel: .settings(.root)))
        precondition(!needsBacking(.dark, sharing: true) && !needsBacking(.dark, displayOptions: true))
        print("PASS: exposed status indicators with Best Fit, hidden controls and docked menus")
    }

    static func checkTopCorners() {
        var menus = ToolbarPresentation()
        let bounds = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        func tap(_ x: CGFloat, _ y: CGFloat, enabled: Bool = true, blocked: Bool = false) -> ToolbarMenu? {
            menus.topCorner(at: CGPoint(x: x, y: y), in: bounds, enabled: enabled, blocked: blocked)
        }
        menus.show(.setlists, docked: false)
        precondition(tap(24, 36) == nil)
        menus.dismissForReading(docked: false)
        menus.show(.tools, docked: false)
        menus.show(nil, docked: false)
        precondition(tap(24, 36, enabled: false) == nil && tap(24, 36, blocked: true) == nil)
        precondition(tap(24, 36) == .setlists && tap(1000, 36) == .tools)
        precondition(tap(306, 52) == .setlists && tap(308, 52) == nil)
        precondition(tap(24, 224) == .setlists && tap(24, 226) == nil)
        precondition(tap(302, 220) == .setlists)
        menus.show(.bookmarks, docked: true)
        menus.show(.search, docked: true)
        menus.dismissForReading(docked: true)
        precondition(tap(1000, 36) == nil)
        menus.show(nil, docked: true)
        precondition(tap(24, 36) == .bookmarks && tap(1000, 36) == .search)
        precondition(tap(716, 52) == nil && tap(718, 52) == .search)
        menus.show(.audio, docked: false)
        menus.show(nil, docked: false)
        precondition(tap(24, 36) == .bookmarks && tap(1000, 36) == .audio)
        print("PASS: top corners, independent menu history, disabled and covered reader")
    }

    static func checkMenuPresentations() {
        func style(_ menu: ToolbarMenu?, split: Bool = false, full: Bool = false, secondary: Bool = false) -> MenuPresentation {
            MenuPresentation.style(for: menu, splitView: split, fullscreenMenus: full, secondary: secondary)
        }
        for menu in [ToolbarMenu.scores, .bookmarks, .setlists] {
            precondition(style(menu) == .floating && style(menu, full: true) == .fullscreen)
            precondition(style(menu, split: true) == .sidebar && style(menu, split: true, full: true) == .sidebar)
            precondition(style(menu, secondary: true) == .sidebar && style(menu, full: true, secondary: true) == .sidebar)
        }
        for full in [false, true] {
            precondition(style(.tools, full: full) == .floating && style(.tools, split: true, full: full) == .sidebar)
            precondition(style(nil, full: full) == .sidebar && style(.search, full: full) == .sidebar)
            precondition(style(.audio, full: full) == .sidebar && style(.tools, full: full, secondary: true) == .sidebar)
        }
        for size in [CGSize(width: 420, height: 900), CGSize(width: 240, height: 998)] {
            func fit(_ w: CGFloat, _ h: CGFloat) -> CGSize {
                MenuPresentation.floatingSize(preferred: size, available: CGSize(width: w, height: h), top: 60, inset: 10)
            }
            precondition(fit(1024, 1322) == size)
            precondition(fit(240, 480) == CGSize(width: 220, height: 410))
            precondition(fit(12, 35) == .zero)
        }
        print("PASS: split, floating and full-screen menus, tool and secondary exceptions, constrained cards")
    }

    static func checkSidebar() {
        precondition(SidebarLayout.width(215) == 320 && SidebarLayout.width(690) == 500)
        precondition(SidebarLayout.fits(width: SidebarLayout.standard, in: 1024))
        precondition(SidebarLayout.fits(width: 424, in: 1024))
        precondition(!SidebarLayout.fits(width: 427, in: 1024))
        var menus = ToolbarPresentation()
        for docked in [false, true] {
            for overlay in [ToolbarMenu.audio, .tools, .search] {
                menus.show(.setlists, docked: docked)
                menus.show(.scores, docked: docked)
                menus.show(overlay, docked: docked)
                precondition(menus.active == overlay)
                let sidebar: ToolbarMenu? = docked ? .scores : nil
                precondition(menus.sidebar == sidebar)
                precondition(menus.statusSurface == (overlay == .audio ? sidebar : overlay))
                menus.show(nil, docked: docked)
                precondition(menus.active == sidebar)
                menus.show(.bookmarks, docked: docked)
                menus.dismissForReading(docked: docked)
                precondition(menus.active == (docked ? .bookmarks : nil))
                menus.show(nil, docked: docked)
                precondition(menus.active == nil)
            }
        }
        // Tools → Annotate dismisses before the reader confirms entry. A paper
        // hold goes straight to the second dismissal. Neither should close a tile.
        for docked in [false, true] {
            for sidebar: ToolbarMenu? in [nil, .scores, .bookmarks, .setlists] {
                var route = ToolbarPresentation()
                route.show(sidebar, docked: docked)
                let expected = docked ? sidebar : nil
                var direct = route
                direct.dismissForReading(docked: docked)
                precondition(direct.active == expected)
                route.show(.tools, docked: docked)
                route.dismissForReading(docked: docked)
                precondition(route.overlay == nil && route.sidebar == expected)
                route.dismissForReading(docked: docked)
                precondition(route.active == direct.active)
            }
        }
        print("PASS: sidebar size, docked selection, overlay routing and status surface")
    }
}
