import SwiftUI

private enum OverlayMetrics {
    static let blockWidth: CGFloat = 320
    static let spacing: CGFloat = 12
    static let pillHeight: CGFloat = 78
    static let circleDiameter: CGFloat = 71
}

struct DisplayOptionsOverlay: View {
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @Environment(FaceGestureEngine.self) private var faceEngine

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            ZStack {
                Rectangle()
                    .fill(Theme.overlay.backdrop)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { shell.showsDisplayOptions = false }
                    .accessibilityIdentifier("displayOptions.dismiss")
                VStack(alignment: .leading, spacing: 0) {
                    header("Display Mode")
                    if isLandscape && !settings.twoUp { landscapeFitRow } else { displayModeRow }
                    header("Options").padding(.top, 14)
                    optionsRow(isLandscape: isLandscape)
                    header("Navigation").padding(.top, 14)
                    navigationRow
                }
                .frame(width: OverlayMetrics.blockWidth)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .overlaySurface()
        .transition(.opacity)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.overlay.header)
            .padding(.bottom, 10)
    }

    private var displayModeRow: some View {
        HStack(spacing: OverlayMetrics.spacing) {
            ForEach(DisplayMode.allCases) { mode in
                OptionPill(
                    label: mode.title, identifier: "displayOptions.mode.\(mode.rawValue)",
                    isSelected: settings.displayMode == mode, width: 98
                ) { selected in
                    DisplayModeGlyph(mode: mode, ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                } action: {
                    settings.displayMode = mode
                }
            }
        }
    }

    private var landscapeFitRow: some View {
        HStack(spacing: OverlayMetrics.spacing) {
            ForEach([false, true], id: \.self) { scrolls in
                OptionPill(
                    label: scrolls ? "Fit Width" : "Fit Page", identifier: "displayOptions.fit.\(scrolls ? "width" : "page")",
                    isSelected: settings.landscapeScroll == scrolls, width: 154
                ) { selected in
                    LandscapeFitGlyph(fitsWidth: scrolls, ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                } action: {
                    settings.landscapeScroll = scrolls
                }
            }
        }
    }

    @ViewBuilder
    private func optionsRow(isLandscape: Bool) -> some View {
        HStack(spacing: OverlayMetrics.spacing) {
            if isLandscape {
                OptionPill(label: "Two-Up", identifier: "displayOptions.tile.two-up", isSelected: settings.twoUp, width: 98) { selected in
                    TwoUpGlyph(ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                } action: { settings.twoUp.toggle() }
                OptionPill(label: "Half Page", identifier: "displayOptions.tile.half page", isSelected: false, width: 98) { _ in
                    HalfPageGlyph(ink: Theme.overlay.tileInk.opacity(0.5))
                } action: {}
                .allowsHitTesting(settings.twoUp)
                sepiaPill(width: 98)
            } else {
                OptionPill(label: "Half Page", identifier: "displayOptions.tile.half page", isSelected: settings.halfPageTurns, width: 154) { selected in
                    HalfPageGlyph(ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                } action: { settings.halfPageTurns.toggle() }
                sepiaPill(width: 154)
            }
        }
    }

    private func sepiaPill(width: CGFloat) -> some View {
        OptionPill(label: "Sepia", identifier: "displayOptions.tile.sepia", isSelected: settings.sepia, width: width) { _ in
            Image(systemName: "sun.horizon").font(.system(size: 38, weight: .regular))
        } action: { settings.sepia.toggle() }
    }

    private var navigationRow: some View {
        HStack(spacing: OverlayMetrics.spacing) {
            OptionCircle(label: "Performance", symbol: "arrow.up.left.and.arrow.down.right", isSelected: settings.performanceMode) {
                settings.performanceMode.toggle()
                if settings.performanceMode {
                    shell.showsDisplayOptions = false
                    shell.controlsVisible = false
                }
            }
            OptionCircle(label: "Cue", symbol: "circle.dashed", isSelected: false) {
                shell.showsDisplayOptions = false
                shell.sheet = .placeholder("Cue")
            }
            OptionCircle(label: "Devices", symbol: "dot.radiowaves.right", isSelected: false) {
                shell.showsDisplayOptions = false
                shell.sheet = .placeholder("Devices")
            }
            OptionCircle(label: "Face", symbol: "face.smiling", isSelected: faceEngine.settings.isEnabled) {
                if FaceGestureEngine.isSupported {
                    faceEngine.update { $0.isEnabled.toggle() }
                } else {
                    shell.showsDisplayOptions = false
                    shell.sheet = .faceSettings
                }
            } onLongPress: {
                shell.showsDisplayOptions = false
                shell.sheet = .faceSettings
            }
        }
    }
}

private struct OptionPill<Glyph: View>: View {
    let label: String
    let identifier: String
    let isSelected: Bool
    let width: CGFloat
    @ViewBuilder let glyph: (Bool) -> Glyph
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            glyph(isSelected)
                .foregroundStyle(isSelected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                .frame(width: width, height: OverlayMetrics.pillHeight)
                .background(isSelected ? Theme.overlay.selectedTile : Theme.overlay.tile, in: Capsule())
                .shadow(color: Theme.shadow.opacity(0.12), radius: 4, y: 2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
    }
}

private struct OptionCircle: View {
    let label: String
    let symbol: String
    let isSelected: Bool
    let action: () -> Void
    var onLongPress: (() -> Void)?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(isSelected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
            .frame(width: OverlayMetrics.circleDiameter, height: OverlayMetrics.circleDiameter)
            .background(isSelected ? Theme.overlay.selectedTile : Theme.overlay.tile, in: Circle())
            .shadow(color: Theme.shadow.opacity(0.12), radius: 4, y: 2)
            .contentShape(Circle())
            .onTapGesture(perform: action)
            .onLongPressGesture { onLongPress?() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
            .accessibilityIdentifier("displayOptions.tile.\(label.lowercased())")
    }
}

private struct PageOutline: View {
    let ink: Color
    var fill: Color = Theme.overlay.glyphShade.opacity(0.55)
    var width: CGFloat = 34
    var height: CGFloat = 46

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ink, lineWidth: 1.8))
            .frame(width: width, height: height)
    }
}

private struct DisplayModeGlyph: View {
    let mode: DisplayMode
    let ink: Color

    var body: some View {
        ZStack {
            if mode != .standard {
                HStack(spacing: 36) {
                    Rectangle().fill(Theme.overlay.glyphShade.opacity(0.6)).frame(width: 5, height: 44)
                    Rectangle().fill(Theme.overlay.glyphShade.opacity(0.6)).frame(width: 5, height: 44)
                }
            }
            PageOutline(ink: ink)
            Image(systemName: arrow)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(ink)
        }
    }

    private var arrow: String {
        switch mode {
        case .standard: "arrow.up"
        case .bestFit: "arrow.left.and.right"
        case .zoomed: "arrow.down"
        }
    }
}

private struct HalfPageGlyph: View {
    let ink: Color

    var body: some View {
        ZStack(alignment: .top) {
            PageOutline(ink: ink, fill: .clear)
            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                .fill(Theme.overlay.glyphShade.opacity(0.75))
                .frame(width: 34, height: 23)
                .overlay(alignment: .bottom) { Rectangle().fill(ink).frame(height: 1.8) }
            PageOutline(ink: ink, fill: .clear)
        }
    }
}

private struct TwoUpGlyph: View {
    let ink: Color

    var body: some View {
        PageOutline(ink: ink, fill: .clear, width: 48, height: 27)
            .overlay { Rectangle().fill(ink).frame(width: 1.8, height: 27) }
    }
}

private struct LandscapeFitGlyph: View {
    let fitsWidth: Bool
    let ink: Color

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Theme.overlay.glyphShade.opacity(0.6))
                .frame(width: fitsWidth ? 44 : 25, height: fitsWidth ? 52 : 25)
            PageOutline(ink: ink, fill: .clear, width: 47, height: 25)
        }
    }
}
