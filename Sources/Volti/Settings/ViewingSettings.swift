import Foundation
import Observation

enum MenuSectionHeaders: String, CaseIterable, Identifiable {
    case hidden, `default`, prominent

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

@MainActor
@Observable
final class ViewingSettings {
    private let defaults = UserDefaults.standard

    var displayMode: DisplayMode { didSet { save(displayMode.rawValue, "displayMode") } }
    var landscapeScroll: Bool { didSet { save(landscapeScroll, "landscapeScroll") } }
    var pageAdvance: PageAdvance { didSet { save(pageAdvance.rawValue, "setting.pageAdvance") } }
    var twoUp: Bool { didSet { save(twoUp, "twoUp") } }
    var halfPageTurns: Bool { didSet { save(halfPageTurns, "halfPageTurns") } }
    var showTurnIndicators: Bool { didSet { save(showTurnIndicators, "setting.showTurnIndicators") } }
    var multiPagePartialTurns: Bool { didSet { save(multiPagePartialTurns, "setting.multiPagePartialTurns") } }
    var sepia: Bool { didSet { save(sepia, "sepia") } }
    var performanceMode: Bool { didSet { save(performanceMode, "performanceMode") } }
    var rightToLeft: Bool {
        didSet {
            save(rightToLeft, "rightToLeft")
            ShortcutStore.shared.rightToLeft = rightToLeft
        }
    }
    var pageTransition: PageTransition { didSet { save(pageTransition.rawValue, "pageTransition") } }
    var flipBetweenScores: Bool { didSet { save(flipBetweenScores, "flipBetweenScores") } }
    var upNext: Bool { didSet { save(upNext, "upNext") } }
    var keepAwake: Bool { didSet { save(keepAwake, "keepAwake") } }
    var showStatusBar: Bool { didSet { save(showStatusBar, "showStatusBar") } }
    var keepSeekBarVisible: Bool { didSet { save(keepSeekBarVisible, "keepSeekBarVisible") } }
    var showIndexStrip: Bool { didSet { save(showIndexStrip, "showIndexStrip") } }
    var sectionHeaders: MenuSectionHeaders { didSet { save(sectionHeaders.rawValue, "setting.sectionHeaders") } }
    var showSectionHeaders: Bool { sectionHeaders != .hidden }
    var interfaceStyle: InterfaceStyle { didSet { save(interfaceStyle.rawValue, "interfaceStyle") } }
    var pageDimming: Bool { didSet { save(pageDimming, "pageDimming") } }
    var showRecentItems: Int { didSet { save(showRecentItems, "showRecentItems") } }

    init() {
        let defaults = UserDefaults.standard
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        displayMode = defaults.string(forKey: "displayMode").flatMap(DisplayMode.init) ?? .bestFit
        landscapeScroll = flag("landscapeScroll", true)
        pageAdvance = defaults.string(forKey: "setting.pageAdvance").flatMap(PageAdvance.init) ?? .visiblePages
        twoUp = flag("twoUp", false)
        halfPageTurns = flag("halfPageTurns", false)
        showTurnIndicators = flag("setting.showTurnIndicators", false)
        multiPagePartialTurns = flag("setting.multiPagePartialTurns", false)
        sepia = flag("sepia", false)
        performanceMode = flag("performanceMode", false)
        rightToLeft = flag("rightToLeft", false)
        pageTransition = defaults.string(forKey: "pageTransition").flatMap(PageTransition.init) ?? .curl
        flipBetweenScores = flag("flipBetweenScores", true)
        upNext = flag("upNext", true)
        keepAwake = flag("keepAwake", false)
        showStatusBar = flag("showStatusBar", true)
        keepSeekBarVisible = flag("keepSeekBarVisible", false)
        showIndexStrip = flag("showIndexStrip", true)
        sectionHeaders = defaults.string(forKey: "setting.sectionHeaders").flatMap(MenuSectionHeaders.init(rawValue:))
            ?? (flag("showSectionHeaders", true) ? .default : .hidden)
        interfaceStyle = defaults.string(forKey: "interfaceStyle").flatMap(InterfaceStyle.init) ?? .system
        pageDimming = flag("pageDimming", false)
        showRecentItems = defaults.object(forKey: "showRecentItems") as? Int ?? 5
        ShortcutStore.shared.rightToLeft = rightToLeft
    }

    var options: ViewingOptions {
        ViewingOptions(
            displayMode: displayMode, landscapeScroll: landscapeScroll, twoUp: twoUp, pageAdvance: pageAdvance,
            halfPageTurns: halfPageTurns, showTurnIndicators: showTurnIndicators, performanceMode: performanceMode,
            rightToLeft: rightToLeft, pageTransition: pageTransition,
            flipBetweenScores: flipBetweenScores)
    }

    func resetToDefaults() {
        SettingsProfiles.clearPreferences()
        reloadFromDefaults()
    }

    func reloadFromDefaults() {
        let fresh = ViewingSettings()
        displayMode = fresh.displayMode
        landscapeScroll = fresh.landscapeScroll
        pageAdvance = fresh.pageAdvance
        twoUp = fresh.twoUp
        halfPageTurns = fresh.halfPageTurns
        showTurnIndicators = fresh.showTurnIndicators
        multiPagePartialTurns = fresh.multiPagePartialTurns
        sepia = fresh.sepia
        performanceMode = fresh.performanceMode
        rightToLeft = fresh.rightToLeft
        pageTransition = fresh.pageTransition
        flipBetweenScores = fresh.flipBetweenScores
        upNext = fresh.upNext
        keepAwake = fresh.keepAwake
        showStatusBar = fresh.showStatusBar
        keepSeekBarVisible = fresh.keepSeekBarVisible
        showIndexStrip = fresh.showIndexStrip
        sectionHeaders = fresh.sectionHeaders
        interfaceStyle = fresh.interfaceStyle
        pageDimming = fresh.pageDimming
        showRecentItems = fresh.showRecentItems
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }
}
