import SwiftUI

struct ThemePage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(ThemeTints.lightKey) private var light = ThemeTints.defaultLight
    @AppStorage(ThemeTints.darkKey) private var dark = ThemeTints.defaultDark
    @AppStorage(ThemeTints.seekKey) private var seek = ThemeTints.defaultSeek
    @AppStorage(IconWeight.key) private var iconWeight: IconWeight = .bold

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "Colours", tint: Theme.settingsTint.appearance) {
                SettingsLinkRow(title: "Presets", route: SettingsRoute.themePresets)
                picker("Tint colour (light)", value: $light)
                picker("Tint colour (dark)", value: $dark)
                picker("Seek bar tint colour", value: $seek, opacity: true)
            }
            SettingsGroup(header: "Interface", tint: Theme.settingsTint.appearance) {
                SettingsPickerRow(title: "Interface style", options: InterfaceStyle.allCases.map { ($0, $0.title) },
                                  selection: $settings.interfaceStyle, menuAtValue: true)
                SettingsLinkRow(title: "Icon weight", value: iconWeight.title, route: SettingsRoute.iconWeight)
            }
            SettingsGroup(header: "Dark Mode", tint: Theme.settingsTint.appearance) {
                SettingsToggleRow(title: "Page dimming", isOn: $settings.pageDimming)
            }
        }
    }

    private func picker(_ title: String, value: Binding<String>, opacity: Bool = false) -> some View {
        ColorPicker(selection: Binding(
            get: { ThemeTints.color(value.wrappedValue) },
            set: { value.wrappedValue = ThemeTints.hex($0, opacity: opacity) }
        ), supportsOpacity: opacity) {
            SettingsLabel(title: title)
        }
        .modifier(SettingsRowFrame(hasIcon: false))
        .accessibilityIdentifier("settings.\(title)")
    }
}

struct ThemePresetsPage: View {
    @AppStorage(ThemeTints.lightKey) private var light = ThemeTints.defaultLight
    @AppStorage(ThemeTints.darkKey) private var dark = ThemeTints.defaultDark

    var body: some View {
        SettingsScroll {
            SettingsGroup(tint: Theme.settingsTint.appearance) {
                ForEach(ThemeTints.presets) { preset in
                    ThemeChoice(title: preset.name, selected: light == preset.light && dark == preset.dark, select: {
                        light = preset.light
                        dark = preset.dark
                    }) {
                        HStack(spacing: 0) {
                            ThemeTints.color(preset.light)
                            ThemeTints.color(preset.dark)
                        }
                        .clipShape(Circle())
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}

struct IconWeightPage: View {
    @AppStorage(IconWeight.key) private var iconWeight: IconWeight = .bold

    var body: some View {
        SettingsScroll {
            SettingsGroup(tint: Theme.settingsTint.appearance) {
                ForEach(IconWeight.allCases) { option in
                    ThemeChoice(title: option.title, selected: iconWeight == option, select: {
                        iconWeight = option
                    }) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 21, weight: option.weight))
                            .foregroundStyle(Theme.settingsTint.appearance)
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}

private struct ThemeChoice<Sample: View>: View {
    let title: String
    let selected: Bool
    let select: () -> Void
    @ViewBuilder let sample: () -> Sample

    var body: some View {
        SettingsCheckRow(isOn: Binding(get: { selected }, set: { if $0 { select() } })) {
            HStack(spacing: 16) {
                sample().frame(width: 26, height: 26).accessibilityHidden(true)
                SettingsLabel(title: title)
            }
        }
        ._trait(SeparatorInsetKey.self, 62)
        .accessibilityIdentifier("settings.\(title)")
    }
}
