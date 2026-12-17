import SwiftUI

/// Keep observing the old flag for profiles saved before the four-way choice.
struct LinkSizePreference: DynamicProperty {
    @AppStorage("setting.linkSize") private var value: Int?
    @AppStorage("setting.largeLinks") private var legacyLarge = false

    var selection: LinkSize {
        get { LinkSize.current(rawValue: value, legacyLarge: legacyLarge) }
        nonmutating set { value = newValue.rawValue }
    }
}

struct LinkSizePage: View {
    private var preference = LinkSizePreference()

    var body: some View {
        SettingsScroll {
            SettingsGroup {
                ForEach(LinkSize.allCases, id: \.self) { size in
                    row(size)
                }
            }
        }
        .environment(\.settingsCardLayout, true)
    }

    private func row(_ size: LinkSize) -> some View {
        let selected = size == preference.selection
        let diameter = size.previewDiameter
        let column = LinkSize.extraLarge.previewDiameter + 2
        return Button {
            preference.selection = size
        } label: {
            HStack(spacing: 16) {
                Circle()
                    .fill(Color.blue.opacity(0.3))
                    .overlay(Circle().stroke(Theme.shadow.opacity(0.3), lineWidth: 1))
                    .frame(width: diameter, height: diameter)
                    .frame(width: column)
                    .accessibilityHidden(true)
                SettingsLabel(title: size.title)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(red: 0.67, green: 0.74, blue: 0.82))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings.linkSize.\(size.rawValue)")
        ._trait(SeparatorInsetKey.self, 20 + column + 16)
    }
}
