import SwiftUI

struct ChromeLayer: View {
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    private var showsTitleBar: Bool { shell.controlsVisible || tabs.isEmpty }

    var body: some View {
        VStack(spacing: 8) {
            if showsTitleBar {
                TitleBar().transition(.move(edge: .top).combined(with: .opacity))
                if tabs.tabs.count > 1 { TabBar().transition(.opacity) }
            }
            Spacer(minLength: 0).allowsHitTesting(false)
            if let model = tabs.active, shell.controlsVisible || settings.keepSeekBarVisible {
                SeekBar(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: shell.controlsVisible)
    }
}
