import SwiftUI

struct MenusPage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(SettingsKeys.fullscreenMenus) private var fullscreenMenus = false

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(tint: Theme.settingsTint.appearance) {
                SettingsToggleRow(title: "Fullscreen menus", isOn: $fullscreenMenus)
                SettingsPickerRow(
                    title: "Section headers",
                    options: MenuSectionHeaders.allCases.map { ($0, $0.title) },
                    selection: $settings.sectionHeaders, menuAtValue: true)
            }
            .padding(.top, 8)

            SettingsGroup(header: "Metadata", tint: Theme.settingsTint.appearance) {
                SettingsLinkRow(title: "Items", route: SettingsRoute.itemMetadata)
                SettingsLinkRow(title: "Setlists", route: SettingsRoute.setlistMetadata)
            }
        }
    }
}

struct ItemMetadataPage: View {
    @AppStorage("setting.itemMetadata") private var selection = RowMetadata.items

    var body: some View {
        MetadataVisibilityList(fields: RowMetadata.itemFields, selection: $selection)
    }
}

struct SetlistMetadataPage: View {
    @AppStorage("setting.setlistMetadata") private var selection = RowMetadata.setlists

    var body: some View {
        MetadataVisibilityList(fields: RowMetadata.setlistFields, selection: $selection)
    }
}

private struct MetadataVisibilityList: View {
    let fields: [MetadataField]
    @Binding var selection: RowMetadata

    var body: some View {
        SettingsScroll {
            SettingsGroup(header: "Show", tint: Theme.settingsTint.appearance) {
                ForEach(fields) { field in
                    let descriptor = field.descriptor
                    SettingsCheckRow(isOn: Binding(
                        get: { selection.shows(field) },
                        set: { if $0 != selection.shows(field) { selection.toggle(field) } }
                    )) {
                        HStack(spacing: 15) {
                            Image.metadataSymbol(descriptor.symbol)
                                .font(.system(size: 21))
                                .foregroundStyle(Theme.settingsTint.appearance)
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            SettingsLabel(title: descriptor.title)
                        }
                    }
                    ._trait(SeparatorInsetKey.self, 63)
                    .accessibilityIdentifier("settings.metadata.\(field.rawValue)")
                }
            }
        }
    }
}
