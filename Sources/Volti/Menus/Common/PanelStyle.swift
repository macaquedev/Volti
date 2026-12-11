import SwiftUI

enum PanelPalette {
    static let sidebar = Color.black
    static let toolsSidebar = Color(white: 0.11)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.118)
    static let group = Color(red: 0.17, green: 0.17, blue: 0.18)
    static let field = Color(white: 0.16)
    static let control = Color(white: 0.17)
    static let selectedRow = Color(white: 0.22)
    static let splitSidebar = Color(white: 0.07)
    static let separator = Color.white.opacity(0.16)
    static let secondaryText = Color(white: 0.56)
    static let accent = Color(red: 0.31, green: 0.67, blue: 0.87)
    static let dim = Color.black.opacity(0.5)
}

struct CircleIconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var tint: Color = .white
    var fill: Color = PanelPalette.control
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.08)))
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
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(isEnabled ? PanelPalette.accent : PanelPalette.control, in: Circle())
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
                .foregroundStyle(isEnabled ? Color.white : Color.white.opacity(0.3))
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(isProminent && isEnabled ? PanelPalette.accent : PanelPalette.control, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.08)))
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

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(PanelPalette.secondaryText)
            field
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier(identifier)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(PanelPalette.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(PanelPalette.field, in: Capsule())
    }

    @ViewBuilder
    private var field: some View {
        let base = TextField("", text: $text, prompt: Text(prompt).foregroundStyle(PanelPalette.secondaryText))
        if let focus { base.focused(focus) } else { base }
    }
}

struct InfoButton: View {
    var identifier = "menu.info"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(PanelPalette.accent)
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
                    .foregroundStyle(.white, PanelPalette.accent)
            } else {
                Image(systemName: "circle").foregroundStyle(Color(white: 0.4))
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
            .foregroundStyle(PanelPalette.secondaryText)
            .textCase(nil)
    }
}

extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: Capsule())
        } else {
            background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        }
    }

    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.12)))
        }
    }

    func panelListRow(insetLeading: CGFloat = 0) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparatorTint(PanelPalette.separator)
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
    let onDismiss: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                PanelPalette.dim
                    .ignoresSafeArea()
                    .onTapGesture(perform: onDismiss)
                    .accessibilityHidden(true)
                content()
                    .frame(width: min(width, proxy.size.width - 32), height: min(height, proxy.size.height - 40))
                    .background(PanelPalette.card, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 10)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.colorScheme, .dark)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

struct CardHeader<Leading: View, Trailing: View>: View {
    let title: String
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .frame(height: 76, alignment: .top)
    }
}

extension View {
    /// A page pushed inside a card's NavigationStack: card-coloured, with the system bar hidden.
    func cardPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PanelPalette.card)
            .toolbar(.hidden, for: .navigationBar)
    }
}
