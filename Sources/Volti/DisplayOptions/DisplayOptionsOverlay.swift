import SwiftUI

struct DisplayOptionsOverlay: View {
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @Environment(FaceGestureEngine.self) private var faceEngine

    var body: some View {
        @Bindable var settings = settings
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .onTapGesture { shell.showsDisplayOptions = false }
            VStack(alignment: .leading, spacing: 14) {
                modePicker($settings.displayMode)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 10), count: 5), spacing: 12) {
                    OptionTile(symbol: "arrow.up.and.down.text.horizontal", title: "Scroll", isOn: settings.landscapeScroll) {
                        settings.landscapeScroll.toggle()
                    }
                    OptionTile(symbol: "square.split.2x1", title: "Two-Up", isOn: settings.twoUp) { settings.twoUp.toggle() }
                    OptionTile(symbol: "rectangle.split.1x2", title: "Half Page", isOn: settings.halfPageTurns) {
                        settings.halfPageTurns.toggle()
                    }
                    OptionTile(symbol: "arrow.turn.down.right", title: "Reflow", isOn: false) { shell.sheet = .placeholder("Reflow") }
                    OptionTile(symbol: "sun.haze", title: "Sepia", isOn: settings.sepia) { settings.sepia.toggle() }
                    OptionTile(symbol: "speedometer", title: "Performance", isOn: settings.performanceMode) {
                        settings.performanceMode.toggle()
                    }
                    if FaceGestureEngine.isSupported {
                        OptionTile(symbol: "face.smiling", title: "Face", isOn: faceEngine.settings.isEnabled) {
                            faceEngine.update { $0.isEnabled.toggle() }
                        } onLongPress: { shell.sheet = .faceSettings }
                    }
                    OptionTile(symbol: "dot.radiowaves.left.and.right", title: "Cue", isOn: false) { shell.sheet = .placeholder("Cue") }
                    OptionTile(symbol: "sidebar.left", title: "Sidebar", isOn: false) { shell.sheet = .placeholder("Sidebar") }
                    OptionTile(symbol: "tv", title: "External", isOn: false) { shell.sheet = .placeholder("External Display") }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.3), radius: 14, y: 4)
            .padding(.leading, 16)
            .padding(.top, 64)
            .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
        }
    }

    private func modePicker(_ mode: Binding<DisplayMode>) -> some View {
        HStack(spacing: 6) {
            ForEach(DisplayMode.allCases) { item in
                let isSelected = mode.wrappedValue == item
                Button { mode.wrappedValue = item } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(isSelected ? Color.openScoreAccent : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("displayOptions.mode.\(item.rawValue)")
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }
}

private struct OptionTile: View {
    let symbol: String
    let title: String
    let isOn: Bool
    let action: () -> Void
    var onLongPress: (() -> Void)?

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .frame(width: 56, height: 46)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(isOn ? Color.openScoreAccent : Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
            Text(title).font(.caption2).lineLimit(1)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onLongPressGesture { onLongPress?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityIdentifier("displayOptions.tile.\(title.lowercased())")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}
