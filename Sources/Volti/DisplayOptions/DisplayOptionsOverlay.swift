import SwiftUI

private enum OverlayMetrics {
    static let blockWidth: CGFloat = 320
    static let spacing: CGFloat = 12
    static let modeWidth = (blockWidth - 2 * spacing) / 3
    static let pillHeight: CGFloat = 78
    static let circleDiameter: CGFloat = 71
}

struct DisplayOptionsOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @Environment(FaceGestureEngine.self) private var faceEngine
    @AppStorage(SettingsKeys.reflow) private var showsReflow = false

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            ZStack {
                Rectangle()
                    .fill(Theme.overlay.backdrop)
                    .overlay(Color.black.opacity(app.isSecondaryWindow ? 0.08 : 0))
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
        .ignoresSafeArea(.container)
        .overlaySurface()
        .transition(.opacity)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15.5, weight: .bold))
            .foregroundStyle(Theme.overlay.header)
            .frame(height: 19)
            .padding(.bottom, 10)
    }

    private var displayModeRow: some View {
        HStack(spacing: OverlayMetrics.spacing) {
            ForEach(DisplayMode.allCases) { mode in
                OptionPill(
                    label: mode.title, identifier: "displayOptions.mode.\(mode.rawValue)",
                    isSelected: settings.displayMode == mode, width: OverlayMetrics.modeWidth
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
                OptionPill(label: "Two-Up", identifier: "displayOptions.tile.two-up", isSelected: settings.twoUp, width: OverlayMetrics.modeWidth) { selected in
                    TwoUpGlyph(ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                } action: { settings.twoUp.toggle() }
                OptionPill(label: "Half Page", identifier: "displayOptions.tile.half page", isSelected: false, width: OverlayMetrics.modeWidth) { _ in
                    HalfPageGlyph(ink: Theme.overlay.tileInk.opacity(0.5))
                } action: {}
                .allowsHitTesting(settings.twoUp)
                sepiaPill(width: OverlayMetrics.modeWidth)
            } else {
                halfPagePill
                sepiaPill(width: 154)
            }
        }
    }

    private var halfPagePill: some View {
        @Bindable var settings = settings
        let selected = settings.halfPageTurns
        return Menu {
            Section("Single Page") {
                Toggle("Partial Turns", isOn: $settings.halfPageTurns)
                Toggle("Show Indicators", isOn: $settings.showTurnIndicators)
            }
            Section("Multi-Page Mode") {
                Toggle("Partial Turns", isOn: $settings.multiPagePartialTurns)
            }
        } label: {
            HalfPageGlyph(ink: selected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
                .modifier(OptionTile(isSelected: selected, width: 154))
        } primaryAction: {
            settings.halfPageTurns.toggle()
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .menuActionDismissBehavior(.disabled)
        .environment(\.colorScheme, selected ? .light : .dark)
        .accessibilityLabel("Half Page")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("displayOptions.tile.half page")
    }

    private func sepiaPill(width: CGFloat) -> some View {
        OptionPill(label: "Sepia", identifier: "displayOptions.tile.sepia", isSelected: settings.sepia, width: width) { _ in
            Image(systemName: "sun.horizon").resizable().scaledToFit().frame(width: 52, height: 36)
        } action: { settings.sepia.toggle() }
    }

    private var navigationRow: some View {
        let column = GridItem(.fixed(OverlayMetrics.circleDiameter), spacing: OverlayMetrics.spacing)
        return LazyVGrid(columns: Array(repeating: column, count: 4), alignment: .leading, spacing: OverlayMetrics.spacing) {
            OptionCircle(label: "Performance", symbol: "arrow.up.left.and.arrow.down.right",
                         isSelected: settings.performanceMode, action: togglePerformance, onLongPress: togglePerformance)
            if !app.isSecondaryWindow {
                OptionCircle(label: "Cue", symbol: "circle.dashed", isSelected: false) {
                    shell.showsDisplayOptions = false
                    shell.sheet = .placeholder("Cue")
                }
            }
            if showsReflow {
                OptionCircle(label: ShortcutAction.reflow.title, symbol: ShortcutAction.reflow.symbol, isSelected: false) {
                    app.perform(.reflow)
                }
            }
            OptionCircle(label: "Devices", symbol: "dot.radiowaves.right", isSelected: false) {
                shell.showsDisplayOptions = false
                shell.sheet = .placeholder("Devices")
            }
            OptionCircle(label: "Face", symbol: "face.smiling", symbolSize: app.isSecondaryWindow ? 32 : 26, isSelected: faceEngine.settings.isEnabled) {
                if FaceGestureEngine.isSupported {
                    faceEngine.update { $0.isEnabled.toggle() }
                } else {
                    showFaceSettings()
                }
            } onLongPress: { showFaceSettings() }
        }
    }

    private func togglePerformance() {
        settings.performanceMode.toggle()
        if settings.performanceMode {
            shell.showsDisplayOptions = false
            shell.controlsVisible = false
        }
    }

    private func showFaceSettings() {
        shell.showsDisplayOptions = false
        shell.panels.panel = .settings(.faceGestures)
    }
}

private struct OptionBackground<Outline: Shape>: View {
    let outline: Outline
    let selected: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        let tile = Theme.overlay.tile.opacity(app.isSecondaryWindow ? 0.86 : 1)
        return outline.fill(selected ? Theme.overlay.selectedTile : tile)
    }
}

private struct OptionTile: ViewModifier {
    let isSelected: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isSelected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
            .frame(width: width, height: OverlayMetrics.pillHeight)
            .background(OptionBackground(outline: Capsule(), selected: isSelected))
            .shadow(color: Theme.shadow.opacity(0.12), radius: 4, y: 2)
            .contentShape(Capsule())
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
            glyph(isSelected).modifier(OptionTile(isSelected: isSelected, width: width))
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
    var symbolSize: CGFloat = 26
    let isSelected: Bool
    let action: () -> Void
    var onLongPress: (() -> Void)?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: symbolSize, weight: .light))
            .foregroundStyle(isSelected ? Theme.overlay.selectedTileInk : Theme.overlay.tileInk)
            .frame(width: OverlayMetrics.circleDiameter, height: OverlayMetrics.circleDiameter)
            .background(OptionBackground(outline: Circle(), selected: isSelected))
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
    var width: CGFloat = 36
    var height: CGFloat = 48
    var radius: CGFloat = 6
    var lineWidth: CGFloat = 2

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .strokeBorder(ink, lineWidth: lineWidth)
            .frame(width: width, height: height)
    }
}

private struct DisplayModeGlyph: View {
    let mode: DisplayMode
    let ink: Color

    var body: some View {
        ZStack {
            // Standard leaves the bottom clear. Best Fit and Zoomed extend past the sides.
            RoundedRectangle(cornerRadius: 1)
                .fill(ink.opacity(0.31))
                .frame(width: shadeSize.width, height: shadeSize.height)
                .offset(y: mode == .standard ? -3 : (mode == .bestFit ? -1 : 0))
            PageOutline(ink: ink)
            Image(systemName: arrow)
                .resizable()
                .frame(width: mode == .bestFit ? 26 : 12, height: mode == .bestFit ? 12 : 21)
                .offset(y: mode == .zoomed ? 2 : -2)
                .foregroundStyle(ink)
        }
    }

    private var shadeSize: CGSize {
        switch mode {
        case .standard: CGSize(width: 32, height: 38)
        case .bestFit: CGSize(width: 40, height: 42)
        case .zoomed: CGSize(width: 44, height: 44)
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
            UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6)
                .fill(ink.opacity(0.31))
                .frame(width: 36, height: 24)
                .overlay(alignment: .bottom) { Rectangle().fill(ink).frame(height: 1) }
            PageOutline(ink: ink)
        }
    }
}

private struct TwoUpGlyph: View {
    let ink: Color

    var body: some View {
        PageOutline(ink: ink, width: 48, height: 27, radius: 4, lineWidth: 1.8)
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
            PageOutline(ink: ink, width: 47, height: 25, radius: 4, lineWidth: 1.8)
        }
    }
}
