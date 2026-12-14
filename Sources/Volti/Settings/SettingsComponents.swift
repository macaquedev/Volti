import SwiftUI

private struct SettingsTintKey: EnvironmentKey {
    static let defaultValue = Theme.settingsTint.general
}

extension EnvironmentValues {
    var settingsTint: Color {
        get { self[SettingsTintKey.self] }
        set { self[SettingsTintKey.self] = newValue }
    }
}

/// Inset-grouped card with a grey header; rows are separated by hairlines inset to the label.
struct SettingsGroup<Content: View>: View {
    var header: String?
    var footer: String?
    var tint: Color = Theme.settingsTint.general
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header {
                Text(header)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .padding(.leading, 20)
                    .accessibilityAddTraits(.isHeader)
            }
            _VariadicView.Tree(SeparatedRows()) { content() }
                .background(Theme.panel.group, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.panel.secondaryText)
                    .padding(.horizontal, 20)
            }
        }
        .environment(\.settingsTint, tint)
    }
}

private struct SeparatedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(children) { child in
                child
                if child.id != children.last?.id {
                    Rectangle().fill(Theme.panel.separator).frame(height: 0.5).padding(.leading, child[SeparatorInsetKey.self])
                }
            }
        }
    }
}

struct SeparatorInsetKey: _ViewTraitKey {
    static let defaultValue: CGFloat = 20
}

private struct SettingsRowFrame: ViewModifier {
    let hasIcon: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            ._trait(SeparatorInsetKey.self, hasIcon ? 63 : 20)
    }
}

struct SettingsLabel: View {
    let title: String
    var symbol: String?
    @Environment(\.settingsTint) private var tint

    var body: some View {
        HStack(spacing: 15) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .light))
                    .foregroundStyle(tint)
                    .frame(width: 28)
            }
            Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
        }
    }
}

struct SettingsToggleRow: View {
    let title: String
    var symbol: String?
    @Binding var isOn: Bool
    var identifier: String?
    @Environment(\.settingsTint) private var tint

    var body: some View {
        Toggle(isOn: $isOn) { SettingsLabel(title: title, symbol: symbol) }
            .tint(tint)
            .modifier(SettingsRowFrame(hasIcon: symbol != nil))
            .accessibilityIdentifier(identifier ?? "settings.\(title)")
    }
}

struct SettingsLinkRow<Route: Hashable>: View {
    let title: String
    var symbol: String?
    var value: String?
    let route: Route

    var body: some View {
        NavigationLink(value: route) {
            HStack {
                SettingsLabel(title: title, symbol: symbol)
                Spacer()
                if let value { Text(value).font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.mutedIcon)
            }
            .modifier(SettingsRowFrame(hasIcon: symbol != nil))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.\(title)")
    }
}

struct SettingsPickerRow<Value: Hashable>: View {
    let title: String
    var symbol: String?
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in Text(option.label).tag(option.value) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack {
                SettingsLabel(title: title, symbol: symbol)
                Spacer()
                Text(options.first { $0.value == selection }?.label ?? "")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.secondaryText)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.panel.menuIndicator)
            }
            .modifier(SettingsRowFrame(hasIcon: symbol != nil))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.\(title)")
    }
}

struct SettingsButtonRow: View {
    let title: String
    var symbol: String?
    var value: String?
    var role: ButtonRole?
    var showsChevron = false
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack {
                SettingsLabel(title: title, symbol: symbol)
                Spacer()
                if let value { Text(value).font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText) }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.panel.mutedIcon)
                }
            }
            .modifier(SettingsRowFrame(hasIcon: symbol != nil))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.\(title)")
    }
}

struct SettingsTextRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .modifier(SettingsRowFrame(hasIcon: false))
    }
}

struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    @Environment(\.settingsTint) private var tint

    var body: some View {
        HStack {
            Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer(minLength: 16)
            Slider(value: $value, in: 0...1)
                .tint(tint)
                .frame(width: 160)
        }
        .modifier(SettingsRowFrame(hasIcon: false))
        .accessibilityIdentifier("settings.\(title)")
    }
}

/// Scrolling body for a settings page inside the card.
struct SettingsScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) { content() }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
    }
}
