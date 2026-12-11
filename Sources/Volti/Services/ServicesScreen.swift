import SwiftUI

struct ServicesScreen: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel).padding()
        }
    }
}
