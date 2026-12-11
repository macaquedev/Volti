import SwiftUI

struct ChromeLayer: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    private var showsReadingChrome: Bool {
        guard !shell.showsDisplayOptions else { return false }
        if tabs.isEmpty { return true }
        return shell.controlsVisible && !settings.performanceMode
    }

    private var showsUtilityPanel: Bool { showsReadingChrome && shell.menu == .audio }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            MetronomeBeatFlash()
            if showsUtilityPanel {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture { shell.dismissMenu() }
                    .accessibilityIdentifier("menu.metronome.dismiss")
            }
            VStack(spacing: 8) {
                if showsReadingChrome {
                    TitleBar().transition(.move(edge: .top).combined(with: .opacity))
                    if tabs.tabs.count > 1 { TabBar().transition(.opacity) }
                }
                Spacer(minLength: 0).allowsHitTesting(false)
                if let model = tabs.active, showsReadingChrome || (settings.keepSeekBarVisible && !shell.showsDisplayOptions) {
                    SeekBar(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if showsUtilityPanel {
                MetronomePanel()
                    .padding(.top, TitleBarMetrics.topInset + TitleBarMetrics.height + 9)
                    .padding(.trailing, 16)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsReadingChrome)
        .animation(.easeOut(duration: 0.18), value: showsUtilityPanel)
    }
}

private struct MetronomeBeatFlash: View {
    @Environment(AudioToolsModel.self) private var audio
    @State private var opacity = 0.0

    var body: some View {
        Rectangle()
            .strokeBorder(Color.utilityBlue, lineWidth: audio.lastBeatWasDownbeat ? 14 : 8)
            .ignoresSafeArea()
            .opacity(opacity)
            .allowsHitTesting(false)
            .onChange(of: audio.beatPulse) {
                guard audio.showsVisualBeat else { return }
                opacity = 0.85
                withAnimation(.easeOut(duration: 0.22)) { opacity = 0 }
            }
    }
}
