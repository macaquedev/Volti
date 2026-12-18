import SwiftUI

private struct SettingsTintKey: EnvironmentKey {
    static let defaultValue = Theme.settingsTint.general
}

private struct SettingsCardLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    // The shared controls also appear in setlist and share sheets with different insets.
    var settingsCardLayout: Bool {
        get { self[SettingsCardLayoutKey.self] }
        set { self[SettingsCardLayoutKey.self] = newValue }
    }

    var settingsTint: Color {
        get { self[SettingsTintKey.self] }
        set { self[SettingsTintKey.self] = newValue }
    }
}

/// Inset-grouped card with a grey header; rows are separated by hairlines inset to the label.
struct SettingsGroup<Content: View>: View {
    @Environment(\.settingsCardLayout) private var cardLayout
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
            _VariadicView.Tree(SeparatedRows(cardLayout: cardLayout)) { content() }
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
    let cardLayout: Bool

    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(children) { child in
                child
                if child.id != children.last?.id {
                    Rectangle().fill(Theme.panel.separator).frame(height: 0.5)
                        .padding(.leading, child[SeparatorInsetKey.self])
                        .padding(.trailing, cardLayout ? 20 : 0)
                        .padding(.top, cardLayout ? -0.5 : 0)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

struct SeparatorInsetKey: _ViewTraitKey {
    static let defaultValue: CGFloat = 20
}

struct SettingsRowFrame: ViewModifier {
    let hasIcon: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
            ._trait(SeparatorInsetKey.self, hasIcon ? 63 : 20)
    }
}

/// Finger positions in the Gestures card. Holds add a thin ring around each contact.
enum GestureIcon: View {
    case swipe, sidebar, tap, doubleTap, twoTap, threeTap, hold, twoHold, threeHold

    var body: some View {
        ZStack {
            switch self {
            case .swipe, .sidebar:
                Capsule().opacity(0.25).frame(width: 30, height: 10)
                if self == .sidebar {
                    Capsule().opacity(0.6).frame(width: 2, height: 26).offset(x: -10)
                }
                finger.offset(x: 10)
            case .tap, .hold:
                finger
            case .doubleTap:
                HStack(spacing: 1) {
                    finger
                    Text("×2").font(.system(size: 10, weight: .bold))
                }
            case .twoTap, .twoHold:
                finger.offset(x: -8)
                finger.offset(x: 8)
            case .threeTap, .threeHold:
                finger.offset(x: -14, y: 3.5)
                finger.offset(y: -3.5)
                finger.offset(x: 14, y: 3.5)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    private var finger: some View {
        Circle().frame(width: 10, height: 10)
            .background {
                if self == .hold || self == .twoHold || self == .threeHold {
                    Circle().strokeBorder(lineWidth: 1).opacity(0.6).frame(width: 14, height: 14)
                }
            }
    }
}

struct SettingsHeaderIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 21))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(width: 44, height: 44)
    }
}

/// Both lists fit inside a scrolling settings card and keep their order in preferences.
struct SettingsOrderList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var showsHandles = false
    let onMove: ([Item]) -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        List {
            ForEach(items) { item in
                row(item)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Theme.panel.group)
                    .listRowSeparatorTint(Theme.panel.separator)
            }
            .onMove { indices, destination in
                var reordered = items
                reordered.move(fromOffsets: indices, toOffset: destination)
                onMove(reordered)
            }
        }
        .darkPanelList()
        .scrollDisabled(true)
        .environment(\.editMode, .constant(showsHandles ? .active : .inactive))
        .frame(height: 52 * CGFloat(items.count))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct SettingsLabel: View {
    let title: String
    var symbol: String?
    var gestureIcon: GestureIcon?
    @Environment(\.settingsTint) private var tint
    @Environment(\.settingsCardLayout) private var cardLayout

    var body: some View {
        HStack(spacing: 15) {
            if let gestureIcon {
                gestureIcon.foregroundStyle(tint)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: cardLayout ? .regular : .light))
                    .foregroundStyle(tint)
                    .frame(width: 28)
            }
            Text(title).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
        }
    }
}

/// Entire rows toggle in the PDF, MIDI and sorting cards.
struct SettingsCheckRow<Label: View>: View {
    let label: Label
    @Binding var isOn: Bool
    @Environment(\.settingsTint) private var tint

    private let hasIcon: Bool

    init(isOn: Binding<Bool>, hasIcon: Bool = false, @ViewBuilder label: () -> Label) {
        self.hasIcon = hasIcon
        _isOn = isOn
        self.label = label()
    }

    init(title: String, isOn: Binding<Bool>) where Label == SettingsLabel {
        self.init(isOn: isOn) { SettingsLabel(title: title) }
    }

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack {
                label
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .modifier(SettingsRowFrame(hasIcon: hasIcon))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SettingsToggleRow: View {
    let title: String
    var symbol: String?
    var gestureIcon: GestureIcon?
    @Binding var isOn: Bool
    var identifier: String?
    @Environment(\.settingsTint) private var tint

    var body: some View {
        Toggle(isOn: $isOn) { SettingsLabel(title: title, symbol: symbol, gestureIcon: gestureIcon) }
            .tint(tint)
            .modifier(SettingsRowFrame(hasIcon: symbol != nil || gestureIcon != nil))
            .accessibilityIdentifier(identifier ?? "settings.\(title)")
    }
}

private extension SettingsLabel {
    func actionRow(value: String?, showsChevron: Bool) -> some View {
        HStack {
            self
            Spacer()
            if let value { Text(value).font(.system(size: 17)).foregroundStyle(Theme.panel.secondaryText) }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.panel.mutedIcon)
            }
        }
        .modifier(SettingsRowFrame(hasIcon: symbol != nil || gestureIcon != nil))
    }
}

struct SettingsLinkRow<Route: Hashable>: View {
    let title: String
    var symbol: String?
    var gestureIcon: GestureIcon?
    var value: String?
    let route: Route

    var body: some View {
        NavigationLink(value: route) {
            SettingsLabel(title: title, symbol: symbol, gestureIcon: gestureIcon)
                .actionRow(value: value, showsChevron: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.\(title)")
    }
}

struct SettingsPickerRow<Value: Hashable>: View {
    let title: String
    var symbol: String?
    var gestureIcon: GestureIcon?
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
                SettingsLabel(title: title, symbol: symbol, gestureIcon: gestureIcon)
                Spacer()
                Text(options.first { $0.value == selection }?.label ?? "")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.secondaryText)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.panel.menuIndicator)
            }
            .modifier(SettingsRowFrame(hasIcon: symbol != nil || gestureIcon != nil))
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
            SettingsLabel(title: title, symbol: symbol).actionRow(value: value, showsChevron: showsChevron)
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
    @Environment(\.settingsCardLayout) private var cardLayout
    var indicators: ScrollIndicatorVisibility = .hidden
    var bottomPadding: CGFloat = 30
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) { content() }
                .padding(.horizontal, cardLayout ? 16 : 20)
                .padding(.top, 4)
                .padding(.bottom, bottomPadding)
        }
        .scrollIndicators(indicators)
    }
}
