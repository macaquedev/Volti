import Foundation

@main
enum ProfileChecks {
    @MainActor static func main() {
        typealias Profiles = SettingsProfiles
        let prefs = TestPreferences.standard
        prefs.set(true, forKey: "restriction.settings")
        prefs.set(1234, forKey: "library.lastScore")
        prefs.set("keep", forKey: "account.id")
        prefs.set([
            "Default": ["keepAwake": true, "restriction.settings": false, "library.lastScore": 0,
                        "settings.activeProfile": "Fake", "account.id": "replace"],
            "Default 2": ["showRecentItems": 9],
            "Solo": ["rightToLeft": true]
        ], forKey: "settings.profiles")
        let settings = ViewingSettings()
        settings.showRecentItems = 17
        precondition(Profiles.active == "Default" && Profiles.names == ["Default 2", "Default 3", "Solo"])
        Profiles.apply(named: "Default 3", to: settings)
        precondition(settings.keepAwake && settings.showRecentItems == 5)
        precondition(prefs.bool(forKey: "restriction.settings") && prefs.integer(forKey: "library.lastScore") == 1234)
        precondition(prefs.string(forKey: "account.id") == "keep")
        precondition(prefs.string(forKey: "settings.activeProfile") == "Default 3")
        Profiles.apply(named: "Default", to: settings)
        precondition(!settings.keepAwake && settings.showRecentItems == 17)
        Profiles.apply(named: "Default 2", to: settings)
        precondition(settings.showRecentItems == 9)
        print("PASS: legacy profile collisions preserve the current Default and private keys")

        Profiles.apply(named: "Solo", to: settings)
        precondition(settings.rightToLeft)
        settings.keepAwake = true
        prefs.set(true, forKey: SettingsKeys.exitTwoUp)
        Profiles.apply(named: "Solo", to: settings)
        Profiles.apply(named: "Missing", to: settings)
        Profiles.create(named: "  \n", to: settings)
        precondition(Profiles.active == "Solo" && settings.keepAwake)
        Profiles.create(named: "  Fresh ", to: settings)
        precondition(Profiles.active == "Fresh" && !settings.keepAwake && !settings.rightToLeft)
        precondition(prefs.object(forKey: SettingsKeys.exitTwoUp) == nil)
        Profiles.create(named: "Solo", duplicating: "Solo", to: settings)
        precondition(Profiles.active == "Solo 2" && settings.keepAwake && settings.rightToLeft)
        precondition(prefs.bool(forKey: SettingsKeys.exitTwoUp))
        settings.showRecentItems = 20
        Profiles.create(named: "Copy", duplicating: "Solo 2", to: settings)
        precondition(Profiles.active == "Copy" && settings.showRecentItems == 20)
        settings.showRecentItems = 11
        Profiles.rename("Copy", to: "Duo")
        precondition(Profiles.active == "Duo" && prefs.string(forKey: "settings.activeProfile") == "Duo")
        precondition(ViewingSettings().showRecentItems == 11)
        Profiles.apply(named: "Solo 2", to: settings)
        precondition(settings.showRecentItems == 20)
        Profiles.apply(named: "Duo", to: settings)
        precondition(settings.showRecentItems == 11)
        print("PASS: fresh settings, live and inactive duplication, switching, autosave and rename")

        Profiles.rename("Default", to: "Other")
        Profiles.delete(named: "Default", to: settings)
        Profiles.delete(named: "Fresh", to: settings)
        precondition(Profiles.active == "Duo" && !Profiles.names.contains("Other"))
        Profiles.delete(named: "Duo", to: settings)
        precondition(Profiles.active == "Default" && settings.showRecentItems == 17)
        precondition(!Profiles.names.contains("Duo") && !Profiles.names.contains("Fresh"))
        settings.resetToDefaults()
        Profiles.apply(named: "Solo", to: settings)
        precondition(settings.keepAwake && settings.rightToLeft)
        Profiles.apply(named: "Default", to: settings)
        precondition(settings.showRecentItems == 5 && !settings.keepAwake)
        precondition(prefs.bool(forKey: "restriction.settings") && prefs.integer(forKey: "library.lastScore") == 1234)
        print("PASS: active deletion restores Default, protected Default and per-profile reset")
        checkGestureCopies(settings)
    }

    @MainActor private static func checkGestureCopies(_ settings: ViewingSettings) {
        let prefs = TestPreferences.standard
        let store = ShortcutStore.shared
        let ignored = "setting.annotationIgnoredTools"
        let find = KeyBinding.command("f")
        SettingsProfiles.create(named: "Stage", to: settings)
        prefs.set(GestureAction.ask.rawValue, forKey: ReaderGesture.hold.key)
        prefs.set(GestureAction.toggleMultiPage.rawValue, forKey: ReaderGesture.twoTap.key)
        prefs.set(GestureAction.metronome.rawValue, forKey: ReaderGesture.threeTap.key)
        prefs.set(ShortcutAction.toggleMetronome.rawValue, forKey: ReaderGesture.twoHold.key)
        prefs.set(ShortcutAction.partialTurns.rawValue, forKey: ReaderGesture.threeHold.key)
        prefs.set(DoubleTapAction.toggleNavigationBar.rawValue, forKey: SettingsKeys.gestureDoubleTap)
        prefs.set(["lasso", "stamp"], forKey: ignored)
        prefs.set(false, forKey: SearchCategory.items.storageKey)
        settings.halfPageTurns = true
        settings.showTurnIndicators = true
        settings.multiPagePartialTurns = true
        store.allowsTurnsWhileEditing = true
        loadLegacyOverrides([.search: []])
        precondition(store.add(find, to: .nextPage) == nil)
        let bindings = prefs.data(forKey: "shortcuts.bindings")!

        func checkStage() {
            precondition(ReaderGesture.hold.selection == .ask && ReaderGesture.twoTap.selection == .toggleMultiPage)
            precondition(ReaderGesture.threeTap.selection == .metronome)
            precondition(ReaderGesture.twoHold.selection == .shortcut(.toggleMetronome))
            precondition(ReaderGesture.threeHold.selection == .shortcut(.partialTurns))
            precondition(prefs.string(forKey: SettingsKeys.gestureDoubleTap) == DoubleTapAction.toggleNavigationBar.rawValue)
            precondition(prefs.object(forKey: ignored) as? [String] == ["lasso", "stamp"])
            precondition(settings.showTurnIndicators && settings.multiPagePartialTurns)
            precondition(!SearchCategory.items.isIncluded && settings.halfPageTurns && store.allowsTurnsWhileEditing)
            precondition(prefs.data(forKey: "shortcuts.bindings") == bindings && store.action(for: find) == .nextPage)
        }

        SettingsProfiles.create(named: "Stage", duplicating: "Stage", to: settings)
        precondition(SettingsProfiles.active == "Stage 2")
        checkStage()
        prefs.set(GestureAction.off.rawValue, forKey: ReaderGesture.hold.key)
        prefs.set([String](), forKey: ignored)
        loadLegacyOverrides([.search: [], .nextPage: []])
        SettingsProfiles.create(named: "Unconfigured", to: settings)
        precondition(ReaderGesture.allCases.map(\.selection) == [.off, .off, .shortcut(.annotate), .off, .off])
        precondition(prefs.object(forKey: SettingsKeys.gestureDoubleTap) == nil && prefs.object(forKey: ignored) == nil)
        precondition(!settings.showTurnIndicators && !settings.multiPagePartialTurns)
        precondition(SearchCategory.items.isIncluded && !settings.halfPageTurns && !store.allowsTurnsWhileEditing)
        precondition(store.action(for: find) == .search)
        SettingsProfiles.create(named: "Rehearsal", duplicating: "Stage", to: settings)
        precondition(SettingsProfiles.active == "Rehearsal")
        checkStage()
        SettingsProfiles.apply(named: "Stage 2", to: settings)
        precondition(ReaderGesture.hold.selection == .off && prefs.string(forKey: ReaderGesture.hold.key) == "")
        precondition(prefs.object(forKey: ignored) as? [String] == [] && store.action(for: find) == nil)
        print("PASS: profile copies isolate gesture actions, explicit Off, annotation tools and shortcut overrides")
    }
}
