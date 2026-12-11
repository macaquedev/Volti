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

    var body: some View {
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
        .animation(.easeInOut(duration: 0.2), value: showsReadingChrome)
    }
}
