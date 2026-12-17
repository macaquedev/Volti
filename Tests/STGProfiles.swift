import Foundation

// A single-threaded test store. Keep profiles and all seeded preferences in memory.
enum TestPreferences {
    static var standard: UserDefaults { store }
    nonisolated(unsafe) private static let store = MemoryDefaults()

    private final class MemoryDefaults: UserDefaults {
        private var values: [String: Any] = [:]
        override func object(forKey key: String) -> Any? { values[key] }
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
        override func dictionaryRepresentation() -> [String: Any] { values }
    }
}

// Stand-ins for platform constants. These values only need to be distinct.
struct UIKeyModifierFlags: OptionSet, Sendable {
    let rawValue: Int
    static let shift = Self(rawValue: 1)
    static let command = Self(rawValue: 2)
    static let alternate = Self(rawValue: 4)
    static let control = Self(rawValue: 8)
}

enum UIKeyCommand {
    static let inputLeftArrow = "left", inputRightArrow = "right"
    static let inputUpArrow = "up", inputDownArrow = "down"
    static let inputPageUp = "page-up", inputPageDown = "page-down"
    static let inputEscape = "\u{1B}", inputDelete = "\u{08}"
}

enum GestureIcon { case twoTap, threeTap, hold, twoHold, threeHold }

@MainActor
func loadLegacyOverrides(_ groups: [ShortcutAction: [KeyBinding]]) {
    let raw = Dictionary(uniqueKeysWithValues: groups.map { ($0.key.rawValue, $0.value) })
    TestPreferences.standard.set(try! JSONEncoder().encode(raw), forKey: "shortcuts.bindings")
    ShortcutStore.shared.reload()
}

@main
enum STGProfiles {
    @MainActor static func main() {
        let prefs = TestPreferences.standard
        let settings = ViewingSettings()
        precondition(settings.sectionHeaders == .default)
        prefs.set(false, forKey: "showSectionHeaders")
        let legacy = ViewingSettings()
        precondition(legacy.sectionHeaders == .hidden && !legacy.showSectionHeaders)
        prefs.removeObject(forKey: "showSectionHeaders")
        let shortcuts = ShortcutStore.shared
        let pedal = KeyBinding("pedal")
        func checkTurns(reversed: Bool) {
            precondition(settings.options.rightToLeft == reversed)
            precondition(shortcuts.action(for: .arrowLeft) == (reversed ? .nextPage : .previousPage))
            precondition(shortcuts.action(for: .arrowRight) == (reversed ? .previousPage : .nextPage))
            for key in [KeyBinding.arrowUp, .pageUp, KeyBinding(" ")] {
                precondition(shortcuts.action(for: key) == .previousPage)
            }
            for key in [KeyBinding.arrowDown, .pageDown, KeyBinding("\r")] {
                precondition(shortcuts.action(for: key) == .nextPage)
            }
        }
        checkTurns(reversed: false)
        prefs.set(true, forKey: "restriction.deleting")
        prefs.set(7, forKey: "library.example")
        precondition(!ShortcutAction.reflow.isAvailable)
        precondition(!ShortcutAction.notes.isAvailable)
        SettingsProfiles.save(named: "Initial")
        let smartKeys = [SettingsKeys.ignoreArticles, SettingsKeys.ignoreSetlistArticles, SettingsKeys.ignoreCategoryArticles]
        for (key, enabled) in zip(smartKeys, [false, true, false]) { prefs.set(enabled, forKey: key) }
        prefs.set(true, forKey: SettingsKeys.legacyNotes)
        precondition(ShortcutAction.notes.isAvailable)
        prefs.set(true, forKey: SettingsKeys.reflow)
        precondition(ShortcutAction.reflow.isAvailable)
        settings.sectionHeaders = .prominent
        settings.showRecentItems = 7
        settings.keepAwake = true
        settings.upNext = false
        settings.pageTransition = .slide
        settings.pageAdvance = .singlePage
        prefs.set(false, forKey: SearchCategory.items.storageKey)
        prefs.set("actions,scores", forKey: SearchCategory.orderKey)
        settings.rightToLeft = true
        checkTurns(reversed: true)
        loadLegacyOverrides([.previousPage: []])
        precondition(shortcuts.add(.arrowRight, to: .goBack) == nil)
        settings.rightToLeft = false
        precondition(shortcuts.action(for: .arrowRight) == .goBack)
        precondition(shortcuts.action(for: .arrowLeft) == .nextPage)
        settings.rightToLeft = true
        shortcuts.reset()
        precondition(shortcuts.add(pedal, to: .nextPage) == nil)
        let shortcut = prefs.data(forKey: "shortcuts.bindings")!
        SettingsProfiles.save(named: "Custom")
        settings.rightToLeft = false
        precondition(shortcuts.action(for: pedal) == .nextPage)
        precondition(SettingsProfiles.names == ["Custom", "Initial"])

        func checkDefaults() {
            precondition(settings.sectionHeaders == .default)
            precondition(settings.showRecentItems == 5 && !settings.keepAwake && settings.upNext)
            precondition(settings.options.pageTransition == .curl && settings.pageAdvance == .visiblePages)
            precondition(SearchCategory.items.isIncluded && prefs.object(forKey: SearchCategory.orderKey) == nil)
            precondition(smartKeys.allSatisfy { prefs.object(forKey: $0) == nil })
            checkTurns(reversed: false)
            precondition(!ShortcutAction.reflow.isAvailable && !ShortcutAction.notes.isAvailable)
            precondition(shortcuts.action(for: pedal) == nil && shortcuts.bindings(for: .nextPage).custom.isEmpty)
        }
        SettingsProfiles.apply(named: "Initial", to: settings)
        precondition(prefs.object(forKey: "shortcuts.bindings") == nil)
        checkDefaults()
        SettingsProfiles.apply(named: "Custom", to: settings)
        precondition(smartKeys.map { prefs.object(forKey: $0) as? Bool } == [false, true, false])
        precondition(ShortcutAction.reflow.isAvailable)
        precondition(ShortcutAction.notes.isAvailable)
        precondition(settings.sectionHeaders == .prominent && settings.showSectionHeaders)
        precondition(settings.showRecentItems == 7 && settings.keepAwake && !settings.upNext)
        precondition(settings.options.pageTransition == .slide && settings.pageAdvance == .singlePage)
        precondition(!SearchCategory.items.isIncluded && prefs.string(forKey: SearchCategory.orderKey) == "actions,scores")
        checkTurns(reversed: true)
        precondition(prefs.data(forKey: "shortcuts.bindings") == shortcut && shortcuts.action(for: pedal) == .nextPage)
        settings.resetToDefaults()
        checkDefaults()
        precondition(SettingsProfiles.names == ["Custom", "Initial"])
        precondition(prefs.bool(forKey: "restriction.deleting") && prefs.integer(forKey: "library.example") == 7)
        checkShortcutProfileRoundTrip(settings)
        checkShortcutRouting()
        checkAnnotationShortcuts()
        checkThemeProfiles(settings)
        print("PASS: profile defaults, live settings, search order, turn direction, shortcut overrides and reset boundaries")
    }
}

@MainActor
private func checkShortcutProfileRoundTrip(_ settings: ViewingSettings) {
    let prefs = TestPreferences.standard
    let store = ShortcutStore.shared
    let bindingsKey = "shortcuts.bindings"
    let pedal = KeyBinding("profile-pedal")
    let find = KeyBinding.command("f")
    defer { settings.resetToDefaults() }

    settings.rightToLeft = true
    let rtlNext = [.arrowLeft] + Array(ShortcutAction.nextPage.defaultBindings.dropFirst())
    loadLegacyOverrides([.previousPage: [], .nextPage: rtlNext + [pedal], .goBack: [.arrowRight], .search: []])
    let oldData = prefs.data(forKey: bindingsKey)
    precondition(store.bindings(for: .previousPage).defaults.isEmpty)
    precondition(store.bindings(for: .nextPage).custom == [pedal])
    precondition(store.action(for: .arrowLeft) == .nextPage && store.action(for: .arrowRight) == .goBack)
    settings.rightToLeft = false
    store.reload()
    precondition(prefs.data(forKey: bindingsKey) == oldData)
    precondition(store.action(for: .arrowLeft) == .nextPage && store.action(for: .arrowRight) == .goBack)
    precondition(store.action(for: pedal) == .nextPage)
    precondition(store.add(find, to: .search) == nil)
    precondition(store.add(pedal, to: .goBack) == .nextPage)
    SettingsProfiles.save(named: "Legacy shortcuts")
    let editedData = prefs.data(forKey: bindingsKey)

    SettingsProfiles.apply(named: "Initial", to: settings)
    precondition(store.action(for: pedal) == nil && store.action(for: .arrowLeft) == .previousPage)
    SettingsProfiles.apply(named: "Legacy shortcuts", to: settings)
    precondition(prefs.data(forKey: bindingsKey) == editedData)
    precondition(store.bindings(for: .search).defaults.isEmpty)
    precondition(store.bindings(for: .search).custom == [find] && store.add(find, to: .goBack) == .search)
    store.remove(.arrowRight, from: .goBack, expected: [.arrowRight])
    store.remove(find, from: .search, expected: [find])
    store.reload()
    precondition(store.action(for: .arrowLeft) == nil && store.action(for: .arrowRight) == .nextPage)
    precondition(store.action(for: find) == nil && store.action(for: pedal) == .nextPage)
    precondition(Set(store.allBindings).count == store.allBindings.count)
    print("PASS: RTL legacy prefixes, explicit-only profiles, inherited fallback and persisted removal")
}

@MainActor
private func checkThemeProfiles(_ settings: ViewingSettings) {
    let prefs = TestPreferences.standard
    let presets = ThemeTints.presets
    precondition(presets.map(\.name) == ["Default", "Purple", "Red", "Orange", "Yellow", "Green", "Teal", "Blue"])
    precondition(ThemeTints.light == "009ECBFF" && ThemeTints.dark == "1AB7E4FF" && ThemeTints.seek == "FFFFFFFF")
    let translucent = ThemeTints.encode(red: -0.1, green: 0.5, blue: 1.2, alpha: 0.25)
    precondition(translucent == "0080FF40")
    prefs.set(translucent, forKey: ThemeTints.seekKey)
    for preset in presets {
        prefs.set(preset.light, forKey: ThemeTints.lightKey)
        prefs.set(preset.dark, forKey: ThemeTints.darkKey)
        precondition(ThemeTints.light == preset.light && ThemeTints.dark == preset.dark && ThemeTints.seek == translucent)
    }
    SettingsProfiles.save(named: "Blue")
    SettingsProfiles.apply(named: "Initial", to: settings)
    precondition(ThemeTints.light == ThemeTints.defaultLight && ThemeTints.dark == ThemeTints.defaultDark)
    precondition(ThemeTints.seek == ThemeTints.defaultSeek)
    SettingsProfiles.apply(named: "Blue", to: settings)
    precondition(ThemeTints.light == presets.last?.light && ThemeTints.dark == presets.last?.dark)
    precondition(ThemeTints.seek == translucent)
    settings.resetToDefaults()
    precondition(ThemeTints.light == ThemeTints.defaultLight && ThemeTints.dark == ThemeTints.defaultDark)
    precondition(ThemeTints.seek == ThemeTints.defaultSeek)
    print("PASS: theme presets, sRGB bounds, seek alpha, live profile restoration and reset")
}

@MainActor
private func checkAnnotationShortcuts() {
    let store = ShortcutStore.shared
    store.reset()
    defer { store.reset() }
    func map(_ count: Int) -> [KeyBinding: AnnotationShortcut] {
        Dictionary(uniqueKeysWithValues: AnnotationShortcut.bindings(presetCount: count, store: store)
            .map { ($0.key, $0.action) })
    }

    let turns: Set<ShortcutAction> = [.previousPage, .nextPage, .partialTurns]
    for action in ShortcutAction.allCases {
        precondition(ReaderKeyMode.reader.accepts(action))
        precondition(!ReaderKeyMode.blocked.accepts(action))
        precondition(ReaderKeyMode.card.accepts(action) == (action == .search))
        precondition(ReaderKeyMode.performance.accepts(action) == (turns.contains(action) || action == .perform))
        precondition(!ReaderKeyMode.annotation(turns: false).accepts(action))
        precondition(ReaderKeyMode.annotation(turns: true).accepts(action) == turns.contains(action))
    }
    let tools: [KeyBinding: AnnotationShortcut] = [
        .command("r"): .ruler, .command("l"): .lasso, .command("t"): .text, .command("e"): .eraser,
        .command("z"): .undo, .command("z", shift: true): .redo,
    ]
    precondition(map(0) == tools)
    precondition(map(1)[.command("1")] == .preset(0) && map(1)[.command("2")] == nil)
    let full = map(9)
    precondition(full.count == tools.count + 9 && full == map(10))
    for index in 0..<9 { precondition(full[.command(String(index + 1))] == .preset(index)) }
    precondition(full[.command("0")] == nil && full[.command("x")] == nil)
    precondition(full[.command("r", shift: true)] == nil && full[KeyBinding("1")] == nil)
    precondition(store.action(for: .command("r")) == .refresh)
    precondition(store.add(.command("r"), to: .nextPage) == nil)
    precondition(map(9) == full)
    store.allowsTurnsWhileEditing = true
    precondition(map(9)[.command("r")] == nil && map(9).count == full.count - 1)
    precondition(store.action(for: .command("r")) == .nextPage)
    print("PASS: annotation tools, live preset slots and enabled page-turn overrides")
}

@MainActor
private func checkShortcutRouting() {
    let store = ShortcutStore.shared
    let prefs = TestPreferences.standard
    let find = KeyBinding.command("f")
    let filter = KeyBinding("f", flags: [.shift, .command])
    precondition(store.action(for: find) == .search && store.action(for: filter) == .filters)
    precondition(filter.display == "⇧⌘F" && filter == .command("f", shift: true))
    for (key, action) in [("o", ShortcutAction.scores), ("e", .metadata), ("b", .bookmarks),
                          ("l", .setlists), ("a", .annotate), ("i", .importScores)] {
        precondition(store.action(for: .command(key)) == action)
    }
    let q = KeyBinding("q")
    let w = KeyBinding("w")
    precondition(store.add(q, to: .previousPage) == nil)
    precondition(store.add(w, to: .previousPage) == nil)
    precondition(store.add(w, to: .goBack) == .previousPage)
    precondition(store.add(q, to: .previousPage) == .previousPage)
    store.reload()
    precondition(store.bindings(for: .previousPage).custom == [q, w])
    precondition(store.action(for: .arrowLeft) == .previousPage && store.action(for: q) == .previousPage)
    store.remove(nil, from: .previousPage, expected: [q])
    precondition(store.bindings(for: .previousPage).custom == [q, w])
    store.remove(q, from: .previousPage, expected: [q, w])
    precondition(store.action(for: q) == nil && store.action(for: w) == .previousPage)
    precondition(store.add(q, to: .goBack) == nil && store.action(for: q) == .goBack)
    store.rightToLeft = true
    precondition(store.action(for: .arrowRight) == .previousPage && store.action(for: .arrowLeft) == .nextPage)
    store.remove(w, from: .previousPage, expected: [w])
    precondition(store.action(for: w) == nil && store.action(for: .arrowRight) == .previousPage)
    store.rightToLeft = false
    precondition(store.add(.arrowLeft, to: .previousPage) == nil)
    precondition(store.add(.arrowLeft, to: .goBack) == .previousPage)
    precondition(store.add(.arrowRight, to: .partialTurns) == nil)
    precondition(store.add(find, to: .partialTurns) == nil)
    store.reload()
    precondition(store.action(for: .arrowRight) == .partialTurns && store.action(for: find) == .partialTurns)
    precondition(store.action(for: .arrowDown) == .nextPage && store.action(for: .arrowUp) == .previousPage)
    precondition(store.action(for: .arrowLeft) == .previousPage)
    precondition(Set(store.allBindings).count == store.allBindings.count)
    store.remove(nil, from: .partialTurns, expected: [.arrowRight, find])
    precondition(store.action(for: .arrowRight) == .nextPage && store.action(for: find) == .search)
    store.remove(.arrowLeft, from: .previousPage, expected: [.arrowLeft])
    precondition(store.bindings(for: .previousPage).custom.isEmpty && store.action(for: .arrowLeft) == .previousPage)
    print("PASS: individual removal, stale menu, custom priority, keyboard defaults, direction and clear")

    loadLegacyOverrides([.search: []])
    precondition(store.add(find, to: .nextPage) == nil)
    precondition(store.add(find, to: .nextPage) == .nextPage)
    store.reload()
    precondition(store.bindings(for: .search).defaults.isEmpty && store.action(for: find) == .nextPage)
    precondition(store.action(for: filter) == .filters && store.action(for: .arrowRight) == .nextPage)
    precondition(Set(store.allBindings).count == store.allBindings.count)

    // A disabled action can explicitly acquire its own default. Keep that key
    // removable and protected from reassignment even after a profile reload.
    for initial in [[KeyBinding](), [q, find]] {
        loadLegacyOverrides([.search: initial])
        if initial.isEmpty { precondition(store.add(find, to: .search) == nil) }
        else { store.remove(q, from: .search, expected: initial) }
        store.reload()
        precondition(store.bindings(for: .search).custom == [find])
        precondition(store.add(find, to: .partialTurns) == .search)
        store.remove(find, from: .search, expected: [find])
        precondition(store.action(for: find) == nil)
    }
    precondition(ReaderGesture.allCases.map(\.selection) == [.off, .off, .shortcut(.annotate), .off, .off])
    precondition(ReaderGesture.allCases.map(\.icon) == [.twoTap, .threeTap, .hold, .twoHold, .threeHold])
    prefs.set(ShortcutAction.search.rawValue, forKey: ReaderGesture.twoTap.key)
    prefs.set("", forKey: ReaderGesture.hold.key)
    precondition(ReaderGesture.twoTap.selection == .shortcut(.search) && ReaderGesture.hold.selection == .off)
    precondition(ReaderGesture.allCases.map(\.defaultValue) == ["", "", "annotate", "", ""])
    store.reset()
    precondition(store.action(for: find) == .search && ReaderGesture.twoTap.selection == .shortcut(.search))
    SettingsProfiles.clearPreferences()
    precondition(ReaderGesture.hold.selection == .shortcut(.annotate) && ReaderGesture.twoTap.selection == .off)
    checkGestureChoices()
    print("PASS: shortcut modifiers, conflict rejection, assignment, reload and independent gesture overrides")
}

private func checkGestureChoices() {
    precondition(DoubleTapAction.allCases.map(\.title) == ["Off", "Show view options", "Toggle navigation bar"])
    precondition(ShortcutAction.askMenu == [.search, .perform, .metadata, .annotate, .links, .buttons,
                                            .rearrange, .crop, .pitch, .piano, .newBookmark])
    let hold = ReaderGesture.hold.groups
    precondition(hold.map(\.header) == ["Actions", "Tools"])
    precondition(hold[0].actions == [.ask, .shortcut(.search), .shortcut(.metadata)])
    precondition(hold[1].actions.map(\.title) == ["Annotate", "Links", "Buttons", "Rearrange", "Crop",
                                               "Pitch", "Tuner", "Piano", "Perform"])
    for gesture in ReaderGesture.allCases {
        let actions = gesture.groups.flatMap(\.actions)
        if gesture != .hold {
            precondition(gesture.groups.map(\.header) == ["Menus", "Navigation", "Audio", "Actions", "Tools"])
            precondition(gesture.groups.map { $0.actions.count } == [9, 10, 3, 6, 9])
            precondition(actions.contains(.metronome) && actions.contains(.shortcut(.toggleMetronome)))
            precondition(actions.contains(.toggleMultiPage) && !actions.contains(.ask))
        }
        precondition(!actions.contains(.shortcut(.filters)) && Set(actions).count == actions.count)
        for action in actions + [.off] {
            TestPreferences.standard.set(action.rawValue, forKey: gesture.key)
            precondition(gesture.selection == action)
        }
        TestPreferences.standard.removeObject(forKey: gesture.key)
    }
    precondition(GestureAction(rawValue: "previousPage") == .shortcut(.previousPage))
    precondition(GestureAction(rawValue: "missing") == .off)
}
