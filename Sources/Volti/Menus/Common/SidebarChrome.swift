import SwiftUI

private struct MenuPresentationKey: EnvironmentKey {
    static let defaultValue = MenuPresentation.sidebar
}

extension EnvironmentValues {
    var menuPresentation: MenuPresentation {
        get { self[MenuPresentationKey.self] }
        set { self[MenuPresentationKey.self] = newValue }
    }
}

extension MenuPresentation {
    var background: Color { self == .floating ? Theme.panel.metadataBackground : Theme.panel.sidebar }
}

/// NavigationStack supplies an opaque background to each destination. Paint
/// each one with the surrounding menu colour as it slides into place.
private struct SidebarDestination: ViewModifier {
    @Environment(\.menuPresentation) private var presentation

    func body(content: Content) -> some View {
        content
            .background(presentation.background)
            .toolbar(.hidden, for: .navigationBar)
    }
}

extension View {
    func sidebarDestination() -> some View { modifier(SidebarDestination()) }
}

/// In full screen, the current navigation destination supplies the bottom-right
/// action capsule. Its bindings and menus still belong to that destination.
struct FullscreenMenuActions: PreferenceKey {
    static var defaultValue: AnyView? { nil }
    static func reduce(value: inout AnyView?, nextValue: () -> AnyView?) {
        if let next = nextValue() { value = next }
    }
}

/// Back button (when pushed) plus the action capsule or full-screen close button.
struct SidebarTopBar<MoreMenu: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(\.menuPresentation) private var presentation
    let identifier: String
    var onBack: (() -> Void)?
    var isEditing: Binding<Bool>?
    var showsMoreWhenIdle = true
    var moreIsHighlighted = false
    @ViewBuilder let moreMenu: () -> MoreMenu

    private var showsMore: Bool { showsMoreWhenIdle || isEditing?.wrappedValue == true }

    private var primarySidebar: Bool { presentation == .sidebar && !app.isSecondaryWindow }

    private var barHeight: CGFloat {
        switch presentation {
        case .sidebar: 52
        case .floating: 64
        case .fullscreen: 60
        }
    }

    var body: some View {
        HStack {
            if let onBack {
                CircleIconButton(symbol: "chevron.left", label: "Back", fill: Theme.panel.floatingControl, action: onBack)
                    .accessibilityIdentifier("menu.\(identifier).back")
            }
            Spacer()
            if presentation == .fullscreen {
                CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.floatingControl) {
                    shell.dismissMenu()
                    withAnimation(Motion.chrome) { shell.controlsVisible = true }
                }
                .accessibilityIdentifier("menu.dismiss")
                .preference(key: FullscreenMenuActions.self, value: AnyView(actions))
            } else {
                actions
            }
        }
        .padding(.horizontal, 10)
        .frame(height: barHeight, alignment: primarySidebar ? .top : .center)
    }

    private var actions: some View {
        let paired = showsMore && isEditing != nil
        let buttonWidth: CGFloat = primarySidebar ? (paired ? 49 : 44) : (showsMore ? 52 : 44)
        return HStack(spacing: primarySidebar && paired ? 7 : 0) {
            if showsMore {
                Menu {
                    moreMenu()
                } label: {
                    Image(systemName: isEditing?.wrappedValue == true ? "chevron.down.circle"
                          : moreIsHighlighted ? "line.3.horizontal.decrease.circle.fill" : "ellipsis.circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(moreIsHighlighted && isEditing?.wrappedValue != true ? Theme.panel.accent : Theme.panel.primaryText)
                        .frame(width: buttonWidth, height: 44)
                        .contentShape(Rectangle())
                }
                .menuOrder(.fixed)
                .tint(Theme.panel.primaryText)
                .accessibilityLabel(isEditing?.wrappedValue == true ? "Actions" : "More")
                .accessibilityIdentifier("menu.\(identifier).more")
            }
            if let isEditing {
                Button {
                    withAnimation(Motion.editToggle) { isEditing.wrappedValue.toggle() }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(isEditing.wrappedValue ? Theme.status.destructive : Theme.panel.primaryText)
                        .frame(width: buttonWidth, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isEditing.wrappedValue ? "Done" : "Edit")
                .accessibilityIdentifier("menu.editMode")
            }
        }
        .padding(.horizontal, showsMore && !app.isSecondaryWindow && !primarySidebar ? 0.5 : 0)
        .background(Theme.panel.floatingControl, in: Capsule())
    }
}

struct SidebarTitle: View {
    let title: String
    var lineLimit = 2
    var subtitle: String?

    var body: some View {
        Text(title)
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(Theme.panel.primaryText)
            .lineLimit(lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: .bottomLeading) {
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.panel.secondaryText)
                        .lineLimit(1)
                        .offset(y: 12)
                }
            }
    }
}

struct SegmentItem<ID: Hashable>: Identifiable {
    let id: ID
    let image: Image
    let label: String
    let defaultLabel: String

    init(id: ID, descriptor: MetadataDescriptor) {
        self.init(id: id, image: .metadataSymbol(descriptor.symbol), label: descriptor.title, defaultLabel: descriptor.defaultTitle)
    }

    init(id: ID, symbol: String, label: String) {
        self.init(id: id, image: Image(systemName: symbol), label: label)
    }

    init(id: ID, image: Image, label: String, defaultLabel: String? = nil) {
        self.id = id
        self.image = image
        self.label = label
        self.defaultLabel = defaultLabel ?? label
    }
}

extension Image {
    static func metadataSymbol(_ symbol: String) -> Image {
        customMetadataSymbol(symbol) ?? Image(systemName: symbol)
    }

    @ViewBuilder static func metadataSymbol(_ symbol: String, pointSize: CGFloat) -> some View {
        if let icon = customMetadataSymbol(symbol) {
            let width = MetadataPropertyDraft.Artwork(rawValue: symbol)?.width ?? 24
            icon.resizable().scaledToFit().frame(width: pointSize * width / 24)
        } else {
            Image(systemName: symbol)
                .font(.system(size: symbol == "theatermasks" ? (pointSize * 5 / 6).rounded() : pointSize))
        }
    }

    static func customMetadataSymbol(_ symbol: String) -> Image? {
        if symbol == MetadataDescriptor.ringsSymbol { return overlappingRings }
        return MetadataPropertyDraft.Artwork(rawValue: symbol)?.image
    }

    /// forScore's Tags glyph: two side-by-side rings that overlap, which SF Symbols lacks.
    private static let overlappingRings: Image = {
        let size = CGSize(width: 18, height: 13.5)
        let lineWidth: CGFloat = 1.3
        let diameter = size.height - lineWidth
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            for x in [lineWidth / 2, size.width - lineWidth / 2 - diameter] {
                let ring = UIBezierPath(ovalIn: CGRect(x: x, y: lineWidth / 2, width: diameter, height: diameter))
                ring.lineWidth = lineWidth
                UIColor.black.setStroke()
                ring.stroke()
            }
        }
        return Image(uiImage: rendered.withRenderingMode(.alwaysTemplate))
    }()
}

enum SegmentTextLayout {
    static func title(_ label: String) -> String {
        label == "Indexes" ? "Table Of Contents" : label
    }

    // Measured selected pills in the six Scores and three Bookmarks segments.
    // Other labels (e.g. Setlists in a picker) use their intrinsic width.
    static func width(_ title: String) -> CGFloat? {
        switch title {
        case "All Scores": 79
        case "Recents": 67
        case "Composers": 88
        case "Genres": 61
        case "Tags": 46
        case "Labels": 57
        case "Bookmarks": 86
        case "Flags": 50
        case "Table Of Contents": 128
        default: nil
        }
    }
}

struct IconSegmentBar<ID: Hashable>: View {
    let items: [SegmentItem<ID>]
    @Binding var selection: ID
    var selectedFill: Color = Theme.panel.accent
    var textOutset: CGFloat = 0
    @AppStorage("setting.textSegments") private var textSegments = false

    var body: some View {
        if textSegments {
            ViewThatFits(in: .horizontal) {
                capsule.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { capsule }
                        .onChange(of: selection, initial: true) {
                            proxy.scrollTo(selection, anchor: .center)
                        }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .padding(.horizontal, -textOutset)
        } else {
            capsule.frame(maxWidth: .infinity)
        }
    }

    private var capsule: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let isSelected = item.id == selection
                let title = textSegments && item.defaultLabel == item.label ? SegmentTextLayout.title(item.label) : item.label
                Button { selection = item.id } label: {
                    Group {
                        if textSegments {
                            Text(title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                        } else {
                            item.image.font(.system(size: 18, weight: .regular))
                        }
                    }
                    .foregroundStyle(isSelected ? Theme.panel.sidebar : Theme.panel.primaryText)
                    .frame(width: textSegments ? SegmentTextLayout.width(title) : 44, height: 32)
                    .background(isSelected ? selectedFill : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityIdentifier("segment.\(item.defaultLabel.lowercased())")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.panel.floatingControl, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
    }
}

/// Bottom-right floating controls: menu-specific capsule, sidebar dock toggle and resize grip.
struct SidebarBottomBar<Leading: View>: View {
    @Environment(\.menuPresentation) private var presentation
    @ViewBuilder let leading: (_ height: CGFloat) -> Leading
    @Environment(ShellModel.self) private var shell

    var body: some View {
        if presentation == .sidebar {
            sidebarBar
        } else {
            // Setlists keep the plus centered. The other full-screen controls
            // sit just to the left of the relocated action capsule.
            let centered = presentation == .floating || shell.menus.sidebar == .setlists
            leading(50)
                .scaleEffect(0.9)
                .padding(.bottom, presentation == .floating ? 7 : 2)
                .padding(.trailing, centered ? 0 : 124)
                .frame(maxWidth: .infinity, alignment: centered ? .center : .trailing)
                .panelSurface()
        }
    }

    private var sidebarBar: some View {
        let panels = shell.panels
        return HStack(spacing: 12) {
            Spacer(minLength: 0)
            leading(44)
            if panels.allowsDock {
                HStack(spacing: 17) {
                    Button {
                        withAnimation(Motion.sidebarDock) { panels.sidebarDocked.toggle() }
                    } label: {
                        Image(systemName: "rectangle.leadingthird.inset.filled")
                            .font(.system(size: 21))
                            .foregroundStyle(Theme.panel.primaryText)
                            .frame(width: 52, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(panels.sidebarDocked ? "Overlay sidebar" : "Dock sidebar")
                    .accessibilityIdentifier("menu.sidebarToggle")
                    ResizeGrip()
                }
                .padding(.trailing, 5.5)
                .glassCapsule()
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .panelSurface()
    }
}

/// Icon buttons sharing one glass capsule, as in the Scores and Bookmarks toolbars.
struct GlassButtonGroup<Content: View>: View {
    var height: CGFloat = 50
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 4) { content() }
            .padding(.horizontal, height == 44 ? 5.25 : 8)
            .frame(height: height)
            .glassCapsule()
    }
}

struct GlassIcon: View {
    let symbol: String
    let label: String
    let identifier: String
    var size: CGFloat = 46
    var iconSize: CGFloat = 21
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

struct GlassCircleButton: View {
    let symbol: String
    let label: String
    let identifier: String
    var size: CGFloat = 50
    var iconSize: CGFloat = 21
    var selected = false
    let action: () -> Void

    var body: some View {
        GlassIcon(symbol: symbol, label: label, identifier: identifier, size: size, iconSize: iconSize, action: action)
            .background {
                Circle()
                    .fill(selected ? Theme.panel.accent : Color.clear)
                    .glassCircle()
                    .allowsHitTesting(false)
            }
    }
}

private struct ResizeGrip: View {
    @Environment(ShellModel.self) private var shell
    @State private var startingWidth: CGFloat?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule().fill(Theme.panel.grip).frame(width: 1.5, height: 22)
            }
        }
        .frame(width: 30, height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    let initial = startingWidth ?? shell.panels.sidebarWidth
                    startingWidth = initial
                    shell.panels.sidebarWidth = SidebarLayout.width(initial + value.translation.width)
                }
                .onEnded { _ in startingWidth = nil }
        )
        .onTapGesture(count: 2) {
            withAnimation(Motion.sidebarDock) { shell.panels.sidebarWidth = SidebarLayout.standard }
        }
        .accessibilityLabel("Resize sidebar")
        .accessibilityIdentifier("menu.resizeGrip")
    }
}
