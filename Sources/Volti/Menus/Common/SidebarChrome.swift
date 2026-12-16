import SwiftUI

/// Back button (when pushed) plus the ⋯ / Edit capsule pinned to the sidebar's top-right.
struct SidebarTopBar<MoreMenu: View>: View {
    let identifier: String
    var onBack: (() -> Void)?
    var isEditing: Binding<Bool>?
    var showsMoreWhenIdle = true
    var moreIsHighlighted = false
    @ViewBuilder let moreMenu: () -> MoreMenu

    private var showsMore: Bool { showsMoreWhenIdle || isEditing?.wrappedValue == true }

    var body: some View {
        HStack {
            if let onBack {
                CircleIconButton(symbol: "chevron.left", label: "Back", fill: Theme.panel.floatingControl, action: onBack)
                    .accessibilityIdentifier("menu.\(identifier).back")
            }
            Spacer()
            HStack(spacing: 0) {
                if showsMore {
                    Menu {
                        moreMenu()
                    } label: {
                        Image(systemName: isEditing?.wrappedValue == true ? "chevron.down.circle"
                              : moreIsHighlighted ? "line.3.horizontal.decrease.circle.fill" : "ellipsis.circle")
                            .font(.system(size: 22, weight: .regular))
                            .foregroundStyle(moreIsHighlighted && isEditing?.wrappedValue != true ? Theme.panel.accent : Theme.panel.primaryText)
                            .frame(width: 52, height: 44)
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
                            .frame(width: showsMore ? 52 : 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isEditing.wrappedValue ? "Done" : "Edit")
                    .accessibilityIdentifier("menu.editMode")
                }
            }
            .padding(.horizontal, showsMore ? 6 : 0)
            .background(Theme.panel.floatingControl, in: Capsule())
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }
}

struct SidebarTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(Theme.panel.primaryText)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SegmentItem<ID: Hashable>: Identifiable {
    let id: ID
    let image: Image
    let label: String

    init(id: ID, symbol: String, label: String) {
        self.init(id: id, image: Image(systemName: symbol), label: label)
    }

    init(id: ID, image: Image, label: String) {
        self.id = id
        self.image = image
        self.label = label
    }
}

extension Image {
    /// forScore's Tags glyph: two side-by-side rings that overlap, which SF Symbols lacks.
    static let overlappingRings: Image = {
        let size = CGSize(width: 18, height: 12)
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

/// Centred icon-only capsule; the selection is a filled pill.
struct IconSegmentBar<ID: Hashable>: View {
    let items: [SegmentItem<ID>]
    @Binding var selection: ID
    var selectedFill: Color = Color(red: 0.2, green: 0.7, blue: 0.9)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let isSelected = item.id == selection
                Button { selection = item.id } label: {
                    item.image
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(isSelected ? Color.black : Theme.panel.primaryText)
                        .frame(width: 44, height: 32)
                        .background(isSelected ? selectedFill : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("segment.\(item.label.lowercased())")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.panel.floatingControl, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
        .frame(maxWidth: .infinity)
    }
}

/// Bottom-right floating controls: menu-specific capsule, sidebar dock toggle and resize grip.
struct SidebarBottomBar<Leading: View>: View {
    @ViewBuilder let leading: () -> Leading
    @Environment(ShellModel.self) private var shell

    var body: some View {
        let panels = shell.panels
        HStack(spacing: 13) {
            Spacer(minLength: 0)
            leading()
            HStack(spacing: 17) {
                Button {
                    withAnimation(Motion.sidebarDock) { panels.sidebarDocked.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 21))
                        .foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(panels.sidebarDocked ? "Overlay sidebar" : "Dock sidebar")
                .accessibilityIdentifier("menu.sidebarToggle")
                ResizeGrip()
            }
            .padding(.trailing, 5)
            .glassCapsule()
        }
        .padding(.leading, 12)
        .padding(.trailing, 11)
        .padding(.bottom, 6)
        .panelSurface()
    }
}

/// Icon buttons sharing one glass capsule, as in the Scores and Bookmarks toolbars.
struct GlassButtonGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 4) { content() }
            .padding(.horizontal, 8)
            .frame(height: 50)
            .glassCapsule()
    }
}

struct GlassIcon: View {
    let symbol: String
    let label: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 46, height: 46)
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21))
                .foregroundStyle(Theme.panel.primaryText)
                .frame(width: 50, height: 50)
                .glassCircle()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

private struct ResizeGrip: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule().fill(Theme.panel.grip).frame(width: 2, height: 30)
            }
        }
        .frame(width: 30, height: 50)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(coordinateSpace: .global).onChanged { value in
                let width = value.location.x + 20
                shell.panels.sidebarWidth = min(PanelState.maximumSidebarWidth, max(PanelState.minimumSidebarWidth, width))
            }
        )
        .accessibilityLabel("Resize sidebar")
        .accessibilityIdentifier("menu.resizeGrip")
    }
}
