import SwiftUI

/// Named snapshots of the viewing and menu settings, so several players can share one iPad.
enum SettingsProfiles {
    private static let storageKey = "settings.profiles"
    private static let viewingKeys = [
        "displayMode", "landscapeScroll", "twoUp", "halfPageTurns", "sepia", "performanceMode", "pageTransition",
        "flipBetweenScores", "upNext", "keepAwake", "showStatusBar", "keepSeekBarVisible", "showIndexStrip",
        "showSectionHeaders", "interfaceStyle", "pageDimming", "showRecentItems",
    ]

    private static var capturedKeys: [String] {
        let defaults = UserDefaults.standard.dictionaryRepresentation().keys
        return viewingKeys + defaults.filter { $0.hasPrefix("setting.") || $0.hasPrefix("search.include.") }
    }

    static var names: [String] {
        (UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]).keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func save(named name: String) {
        let defaults = UserDefaults.standard
        var snapshot: [String: Any] = [:]
        for key in capturedKeys { if let value = defaults.object(forKey: key) { snapshot[key] = value } }
        var all = defaults.dictionary(forKey: storageKey) ?? [:]
        all[name] = snapshot
        defaults.set(all, forKey: storageKey)
    }

    @MainActor
    static func apply(named name: String, to settings: ViewingSettings) {
        let defaults = UserDefaults.standard
        guard let snapshot = defaults.dictionary(forKey: storageKey)?[name] as? [String: Any] else { return }
        for (key, value) in snapshot { defaults.set(value, forKey: key) }
        settings.reloadFromDefaults()
    }

    static func delete(named name: String) {
        var all = UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]
        all[name] = nil
        UserDefaults.standard.set(all, forKey: storageKey)
    }
}

extension ViewingSettings {
    func reloadFromDefaults() {
        let fresh = ViewingSettings()
        displayMode = fresh.displayMode
        landscapeScroll = fresh.landscapeScroll
        twoUp = fresh.twoUp
        halfPageTurns = fresh.halfPageTurns
        sepia = fresh.sepia
        performanceMode = fresh.performanceMode
        pageTransition = fresh.pageTransition
        flipBetweenScores = fresh.flipBetweenScores
        upNext = fresh.upNext
        keepAwake = fresh.keepAwake
        showStatusBar = fresh.showStatusBar
        keepSeekBarVisible = fresh.keepSeekBarVisible
        showIndexStrip = fresh.showIndexStrip
        showSectionHeaders = fresh.showSectionHeaders
        interfaceStyle = fresh.interfaceStyle
        pageDimming = fresh.pageDimming
        showRecentItems = fresh.showRecentItems
    }
}

struct ProfilesPage: View {
    @Environment(ViewingSettings.self) private var settings
    @State private var names = SettingsProfiles.names
    @State private var naming = false
    @State private var newName = ""
    @State private var applied: String?

    var body: some View {
        SettingsScroll {
            if !names.isEmpty {
                SettingsGroup(header: "Profiles", footer: "Tap a profile to switch to its settings.") {
                    ForEach(names, id: \.self) { name in
                        HStack {
                            SettingsButtonRow(title: name, value: applied == name ? "Applied" : nil) {
                                SettingsProfiles.apply(named: name, to: settings)
                                applied = name
                            }
                            Button(role: .destructive) {
                                SettingsProfiles.delete(named: name)
                                names = SettingsProfiles.names
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(Theme.status.destructive)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 18)
                            .accessibilityLabel("Delete \(name)")
                        }
                    }
                }
            }
            SettingsGroup(footer: "Saves the current settings under a name.") {
                SettingsButtonRow(title: "Save Current Settings\u{2026}", symbol: "plus.circle") {
                    newName = ""
                    naming = true
                }
            }
        }
        .alert("New Profile", isPresented: $naming) {
            TextField("Name", text: $newName).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                SettingsProfiles.save(named: name)
                names = SettingsProfiles.names
            }
        }
    }
}
