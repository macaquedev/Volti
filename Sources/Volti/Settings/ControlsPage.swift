import SwiftUI

struct ControlsPage: View {
    @Environment(ViewingSettings.self) private var settings
    @AppStorage(SettingsKeys.autoHideControls) private var autoHide = true
    @AppStorage(SettingsKeys.bestFitControls) private var bestFit = false
    @AppStorage("setting.showSingleTab") private var showSingleTab = false
    @AppStorage("setting.fullWidthSeekBar") private var fullWidth = false

    var body: some View {
        @Bindable var settings = settings
        SettingsScroll {
            SettingsGroup(header: "Title Bar", tint: Theme.settingsTint.appearance) {
                toggle("Automatically hide controls", .hide, $autoHide)
                SettingsPickerRow(title: "Page adjustment", symbol: "rectangle.inset.filled",
                                  options: [(true, "Best Fit"), (false, "Scroll")], selection: $bestFit, menuAtValue: true)
            }
            SettingsGroup(header: "Visibility", tint: Theme.settingsTint.appearance) {
                toggle("Always show tab bar", .tabs, $showSingleTab)
                toggle("Always show seek bar", .seek, $settings.keepSeekBarVisible)
            }
            SettingsGroup(header: "Seek bar", tint: Theme.settingsTint.appearance) {
                toggle("Full width", .fullWidth, $fullWidth)
            }
        }
    }

    private func toggle(_ title: String, _ icon: BarIcon, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            HStack(spacing: 15) {
                icon.foregroundStyle(Theme.settingsTint.appearance).accessibilityHidden(true)
                SettingsLabel(title: title)
            }
        }
        .tint(Theme.settingsTint.appearance)
        .modifier(SettingsRowFrame(hasIcon: true))
        .accessibilityIdentifier("settings.\(title)")
    }

    private enum BarIcon: View {
        case hide, tabs, seek, fullWidth

        var body: some View {
            ZStack {
                RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1.7)
                RoundedRectangle(cornerRadius: 1)
                    .frame(width: self == .seek ? 17 : 21, height: self == .hide ? 1 : 4)
                    .offset(y: self == .hide || self == .tabs ? -6 : 6)
                if self == .hide {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .offset(y: 2)
                }
            }
            .frame(width: 28, height: 22)
        }
    }
}
