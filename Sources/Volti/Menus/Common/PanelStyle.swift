import SwiftUI

struct CircleIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var tint: Color = Theme.panel.primaryText
    var fill: Color = Theme.panel.control
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panel.controlOutline))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct FilledCheckButton: View {
    let label: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 44, height: 44)
                .background(isEnabled ? Theme.panel.accent : Theme.panel.control, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

struct PillTextButton: View {
    let title: String
    var isEnabled = true
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isEnabled ? Theme.panel.primaryText : Theme.panel.disabledLabel)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(isProminent && isEnabled ? Theme.panel.accent : Theme.panel.control, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

struct FindField: View {
    @Binding var text: String
    var prompt = "Find"
    var identifier = "menu.find"
    var focus: FocusState<Bool>.Binding?
    var capitalization: TextInputAutocapitalization = .never

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.panel.secondaryText)
            field
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
                .textInputAutocapitalization(capitalization)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.panel.field, Theme.panel.primaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Theme.panel.field, in: Capsule())
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.panel.secondaryText))
        if let focus { base.focused(focus) } else { base }
    }
}

struct InfoButton: View {
    var symbol = "info.circle"
    var identifier = "menu.info"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.panel.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Info")
        .accessibilityIdentifier(identifier)
    }
}

struct SelectionCircle: View {
    let isSelected: Bool

    var body: some View {
        Group {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Theme.panel.primaryText, Theme.panel.accent)
            } else {
                Image(systemName: "circle").foregroundStyle(Theme.panel.disabledText)
            }
        }
        .font(.system(size: 24, weight: .light))
        .frame(width: 30)
    }
}

struct PanelSectionHeader: View {
    let title: String
    var size: CGFloat = 20

    var body: some View {
        Text(title)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Theme.panel.secondaryText)
            .textCase(nil)
    }
}

extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(Theme.panel.glass, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.panel.glassOutline))
        }
    }

    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: Circle())
        } else {
            background(Theme.panel.glass, in: Circle())
                .overlay(Circle().strokeBorder(Theme.panel.glassOutline))
        }
    }

    func panelListRow(insetLeading: CGFloat = 0) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparatorTint(Theme.panel.separator)
            .listRowInsets(EdgeInsets(top: 0, leading: insetLeading, bottom: 0, trailing: 0))
    }

    /// Plain-list section headers ignore `contentMargins`, so they need the row content column as explicit padding.
    func panelSectionHeader(leading: CGFloat, background: Color) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, leading)
            .background(background)
            .listRowInsets(EdgeInsets())
    }

    func darkPanelList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 52)
    }
}

/// Centred dark modal card used by New Bookmark, Settings and Backups.
struct CenteredCard<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                content()
                    .frame(width: min(width, proxy.size.width - 32), height: min(height, proxy.size.height - 40))
                    .background(Theme.panel.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .shadow(color: Theme.shadow.opacity(0.4), radius: 30, y: 10)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea(.keyboard)
        .panelSurface()
    }
}

struct CardHeader<Leading: View, Trailing: View>: View {
    let title: String
    var topInset: CGFloat = 16
    var height: CGFloat = 76
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.panel.primaryText)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, topInset)
        .frame(height: height, alignment: .top)
    }
}

extension View {
    /// A page pushed inside a card's NavigationStack: card-coloured, with the system bar hidden.
    func cardPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.panel.card)
            .toolbar(.hidden, for: .navigationBar)
    }
}
