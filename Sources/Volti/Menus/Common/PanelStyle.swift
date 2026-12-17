import SwiftUI

/// In a contextual menu the second tap, inside this submenu, confirms deletion.
struct PanelDeleteMenu: View {
    let action: () -> Void

    var body: some View {
        Menu {
            Button("Delete", systemImage: "trash", role: .destructive, action: action)
            Button("Cancel", systemImage: "trash.slash") {}.tint(Theme.panel.primaryText)
        } label: {
            Label("Delete…", systemImage: "trash").foregroundStyle(.red)
        }
        .tint(.red)
    }
}

/// iPad action sheets omit the suppression switch, so the custom prompts
/// use the same controls with different arrangements.
struct RememberChoiceToggle: View {
    @Binding var remember: Bool
    let spacing: CGFloat
    let identifier: String

    var body: some View {
        HStack(spacing: spacing) {
            Text("Always:").font(.system(size: 13)).foregroundStyle(.secondary)
            Toggle("Always", isOn: $remember)
                .labelsHidden()
                .tint(Theme.panel.accent)
                .accessibilityIdentifier(identifier)
        }
    }
}

struct PromptChoiceButton: View {
    let title: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(destructive ? Theme.status.destructiveText : Theme.panel.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Theme.panel.ink.opacity(0.20), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct CircleIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat?
    var tint: Color = Theme.panel.primaryText
    var fill: Color = Theme.panel.control
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize ?? size * 0.42, weight: .regular))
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
    var weight: Font.Weight = .medium
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: weight))
                .foregroundStyle(isEnabled ? Color.white : Theme.panel.disabledLabel)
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
    var disabledFill: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isEnabled ? Theme.panel.primaryText : Theme.panel.disabledLabel)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(isEnabled && isProminent ? Theme.panel.accent : Theme.panel.control, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .background(isEnabled ? Color.clear : disabledFill ?? .clear, in: Capsule())
    }
}

struct FindField: View {
    @Binding var text: String
    var prompt = "Find"
    var identifier = "menu.find"
    var focus: FocusState<Bool>.Binding?
    var capitalization: TextInputAutocapitalization = .never
    var glass = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(glass ? Theme.panel.primaryText : Theme.panel.secondaryText)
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
        .background {
            if glass { Capsule().fill(.clear).glassCapsule() }
            else { Capsule().fill(Theme.panel.field) }
        }
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.panel.secondaryText))
        if let focus { base.focused(focus) } else { base.modifier(MenuFindFocus()) }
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

private struct PanelListRow: ViewModifier {
    @Environment(\.menuPresentation) private var presentation
    let inset: CGFloat
    let fill: Color?

    func body(content: Content) -> some View {
        // Floating lists use a raised card colour, including on unselected rows.
        content
            .listRowBackground(fill ?? (presentation == .floating ? presentation.background : nil))
            .listRowSeparatorTint(Theme.panel.separator)
            .listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: 0))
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

    func panelListRow(insetLeading: CGFloat = 0, selected: Bool = false, highlight: Color? = nil) -> some View {
        modifier(PanelListRow(inset: insetLeading, fill: highlight ?? (selected ? Theme.panel.selectedRow : nil)))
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

/// Swipe actions default to the filled form of a symbol, even when the
/// surrounding panel uses outlines. Supply the chosen glyph directly.
struct PanelActionLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    init(_ title: LocalizedStringKey, systemImage: String) {
        self.title = title
        symbol = systemImage
    }

    var body: some View {
        Label { Text(title) } icon: {
            if let image = UIImage(systemName: symbol) {
                Image(uiImage: image).renderingMode(.template)
            }
        }
    }
}

/// A panel's accent otherwise overrides the destructive swipe color.
struct DeleteSwipeButton: View {
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            PanelActionLabel("Delete", systemImage: "trash")
        }
        .tint(Theme.status.destructive)
    }
}

private struct CoveredCard: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

extension View {
    /// Only the initial card dims the reader. A second card moves the first
    /// one back, leaving a narrow strip visible above it.
    func nestedCard<Content: View>(isPresented: Binding<Bool>, height: CGFloat = 640,
                                   backdrop: Color = .clear, onDismiss: (() -> Void)? = nil,
                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        preference(key: CoveredCard.self, value: isPresented.wrappedValue)
            .fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
                CenteredCard(width: 580, height: height, content: content)
                    .ignoresSafeArea(.container)
                    .background {
                        backdrop.ignoresSafeArea().contentShape(Rectangle())
                            .onTapGesture { isPresented.wrappedValue = false }
                            .accessibilityHidden(true)
                    }
                    .panelOverlay()
            }
    }
}

struct CenteredCard<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    var respectsKeyboard = false
    @ViewBuilder let content: () -> Content
    @State private var covered = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                content()
                    .frame(width: min(width, proxy.size.width - 32), height: min(height, proxy.size.height - 40))
                    .background(Theme.panel.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .overlay {
                        if covered {
                            RoundedRectangle(cornerRadius: 36, style: .continuous).fill(Theme.panel.scrim)
                        }
                    }
                    .shadow(color: Theme.shadow.opacity(0.4), radius: 30, y: 10)
                    .scaleEffect(covered ? 0.94 : 1)
                    .offset(y: covered ? -31 : 0)
                    .animation(Motion.sheet(opening: covered), value: covered)
                    .onPreferenceChange(CoveredCard.self) { covered = $0 }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea(.keyboard, edges: respectsKeyboard ? [] : .bottom)
        .panelSurface()
    }
}

struct CardHeader<Leading: View, Trailing: View>: View {
    let title: String
    var topInset: CGFloat = 16
    var horizontalInset: CGFloat = 16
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
        .padding(.horizontal, horizontalInset)
        .padding(.top, topInset)
        .frame(height: height, alignment: .top)
    }
}

extension View {
    /// A page pushed inside a card's NavigationStack: card-coloured, with the system bar hidden.
    func cardPage(background: Color = Theme.panel.card) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(background)
            .toolbar(.hidden, for: .navigationBar)
    }
}
