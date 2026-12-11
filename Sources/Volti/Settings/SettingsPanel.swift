import SwiftUI

struct SettingsPanel: View {
    let initialPage: SettingsPage
    @Environment(ShellModel.self) private var shell

    var body: some View {
        VStack {
            CardHeader(title: "Settings") { EmptyView() } trailing: {
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
            }
            Spacer()
        }
    }
}
