import SwiftUI

/// The currently selected profile lives in ordinary preferences, including across launches.
/// Save it when leaving, so edits made anywhere in the app follow the profile.
@MainActor
enum SettingsProfiles {
    typealias Snapshot = [String: Any]
    static let defaultName = "Default"
    private static let storageKey = "settings.profiles"
    private static let activeKey = "settings.activeProfile"
    private static let viewingKeys: Set<String> = [
        "displayMode", "landscapeScroll", "twoUp", "halfPageTurns", "sepia", "performanceMode", "rightToLeft", "pageTransition",
        "flipBetweenScores", "upNext", "keepAwake", "showStatusBar", "keepSeekBarVisible", "showIndexStrip",
        "showSectionHeaders", "interfaceStyle", "pageDimming", "showRecentItems", "shortcuts.bindings",
    ]

    // Both the header menu and any open management sheets observe one catalog.
    @MainActor
    @Observable
    fileprivate final class Catalog {
        var snapshots: [String: Any]
        var active: String

        init() {
            let defaults = UserDefaults.standard
            var saved = defaults.dictionary(forKey: storageKey) ?? [:]
            let selection = defaults.string(forKey: activeKey)
            // The old snapshot picker allowed a user-created “Default”.
            if selection == nil, let old = saved[defaultName] {
                saved[uniqueName(defaultName, in: saved)] = old
                saved[defaultName] = nil
            }
            snapshots = saved
            if let selection, saved[selection] is Snapshot { active = selection }
            else { active = defaultName }
        }

        func persist() {
            UserDefaults.standard.set(snapshots, forKey: storageKey)
            UserDefaults.standard.set(active, forKey: activeKey)
        }
    }

    private static let catalog = Catalog()
    static var active: String { catalog.active }
    static var names: [String] {
        catalog.snapshots.compactMap { name, value in
            name != defaultName && value is Snapshot ? name : nil
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func uniqueName(_ base: String, in saved: [String: Any]) -> String {
        var name = base
        var suffix = 2
        while name == defaultName || saved[name] != nil {
            name = "\(base) \(suffix)"
            suffix += 1
        }
        return name
    }

    private static func includes(_ key: String) -> Bool {
        viewingKeys.contains(key) || key.hasPrefix("setting.") || key.hasPrefix("search.include.")
    }

    private static var live: Snapshot {
        UserDefaults.standard.dictionaryRepresentation().filter { includes($0.key) }
    }

    static func clearPreferences() {
        for key in live.keys { UserDefaults.standard.removeObject(forKey: key) }
        ShortcutStore.shared.reset()
    }

    @discardableResult
    static func save(named input: String, values: Snapshot? = nil) -> String? {
        let base = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        let name = uniqueName(base, in: catalog.snapshots)
        catalog.snapshots[name] = values ?? live
        catalog.persist()
        return name
    }

    static func create(named input: String, duplicating source: String? = nil, to settings: ViewingSettings) {
        var values: Snapshot = [:]
        if let source {
            guard let copy = source == active ? live : catalog.snapshots[source] as? Snapshot else { return }
            values = copy
        }
        if let name = save(named: input, values: values) { apply(named: name, to: settings) }
    }

    static func apply(named name: String, to settings: ViewingSettings) {
        guard name != active, let snapshot = catalog.snapshots[name] as? Snapshot else { return }
        let defaults = UserDefaults.standard
        let outgoing = live
        catalog.snapshots[active] = outgoing
        for key in outgoing.keys where snapshot[key] == nil { defaults.removeObject(forKey: key) }
        // A legacy dictionary may contain unrelated keys. Never apply them.
        for (key, value) in snapshot where includes(key) { defaults.set(value, forKey: key) }
        catalog.active = name
        catalog.persist()
        ShortcutStore.shared.reload()
        settings.reloadFromDefaults()
    }

    static func rename(_ name: String, to input: String) {
        let base = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != defaultName, !base.isEmpty, base != name,
              let old = catalog.snapshots.removeValue(forKey: name) else { return }
        let newName = uniqueName(base, in: catalog.snapshots)
        catalog.snapshots[newName] = old
        if active == name { catalog.active = newName }
        catalog.persist()
    }

    static func delete(named name: String, to settings: ViewingSettings) {
        guard name != defaultName else { return }
        if active == name { apply(named: defaultName, to: settings) }
        guard active != name else { return }
        catalog.snapshots[name] = nil
        catalog.persist()
    }
}

struct ProfilesPage: View {
    @Environment(ViewingSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var prompt: ProfilePrompt?
    @State private var deleting: String?

    var body: some View {
        VStack(spacing: 0) {
            CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22, fill: Theme.panel.headerControl) {
                dismiss()
            }
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .trailing)
            SidebarTitle(title: "Profiles").frame(height: 52).padding(.horizontal, 16)
            List {
                Section {
                    row(SettingsProfiles.defaultName)
                    ForEach(SettingsProfiles.names, id: \.self) { name in
                        row(name)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                DeleteSwipeButton { deleting = name }
                                Button("Rename", systemImage: "character.cursor.ibeam") { prompt = .rename(name) }
                                    .tint(.orange)
                                Button("Duplicate", systemImage: "plus.square.on.square") { prompt = .duplicate(name) }
                                    .tint(.yellow)
                            }
                    }
                }
                Section {
                    Button { prompt = .create } label: { label("New Profile…", symbol: "plus") }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Theme.panel.group)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(35)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollContentBackground(.hidden)
        }
        .background(Theme.panel.card)
        .modifier(ProfileAlert(prompt: $prompt))
        .confirmationDialog("Are you sure?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { name in
            Button("Delete", role: .destructive) { SettingsProfiles.delete(named: name, to: settings) }
        }
    }

    private func row(_ name: String) -> some View {
        let selected = SettingsProfiles.active == name
        return Button { SettingsProfiles.apply(named: name, to: settings) } label: {
            HStack {
                label(name, symbol: "person")
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent).padding(.trailing, 20)
                }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Theme.panel.group)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ name: String, symbol: String) -> some View {
        HStack(spacing: 17) {
            Image(systemName: symbol).font(.system(size: 21)).foregroundStyle(Theme.panel.accent).frame(width: 23)
            Text(name).foregroundStyle(Theme.panel.primaryText)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct ProfilesButton: View {
    @Environment(ViewingSettings.self) private var settings
    @State private var managing = false
    @State private var prompt: ProfilePrompt?

    var body: some View {
        let names = SettingsProfiles.names
        Menu {
            Section("Profiles") {
                Picker("Profiles", selection: Binding(
                    get: { SettingsProfiles.active },
                    set: { SettingsProfiles.apply(named: $0, to: settings) }
                )) {
                    ForEach([SettingsProfiles.defaultName] + names, id: \.self) { name in
                        Label(name, systemImage: "person").tag(name)
                    }
                }
                .pickerStyle(.inline)
            }
            if names.isEmpty {
                Button("New Profile…", systemImage: "plus") { prompt = .create }
            } else {
                Button("Manage…", systemImage: "person.2") { managing = true }
            }
        } label: {
            SettingsHeaderIcon(symbol: "person.crop.circle")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profiles")
        .accessibilityIdentifier("settings.profiles")
        .modifier(ProfileAlert(prompt: $prompt))
        .sheet(isPresented: $managing) {
            if #available(iOS 18.0, *) {
                ProfilesPage().frame(idealWidth: 580, idealHeight: 640).presentationSizing(.fitted).panelPresentation()
            } else {
                ProfilesPage().panelPresentation()
            }
        }
    }
}

private enum ProfilePrompt {
    case create, duplicate(String), rename(String)

    var title: String {
        switch self {
        case .create: "New Profile"
        case .duplicate: "Duplicate Profile"
        case .rename(let name): "Rename “\(name)”"
        }
    }
}

private struct ProfileAlert: ViewModifier {
    @Environment(ViewingSettings.self) private var settings
    @Binding var prompt: ProfilePrompt?
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert(prompt?.title ?? "", isPresented: Binding(
            get: { prompt != nil }, set: { if !$0 { prompt = nil } }
        ), presenting: prompt) { action in
            TextField("", text: $name).alertTextField()
            Button("Cancel", role: .cancel) { name = "" }
            switch action {
            case .create:
                Button("Create") { SettingsProfiles.create(named: name, to: settings); name = "" }
            case .duplicate(let source):
                Button("Duplicate") { SettingsProfiles.create(named: name, duplicating: source, to: settings); name = "" }
            case .rename(let source):
                Button("Rename") { SettingsProfiles.rename(source, to: name); name = "" }
            }
        } message: { _ in Text("Please enter a new profile name:") }
    }
}
