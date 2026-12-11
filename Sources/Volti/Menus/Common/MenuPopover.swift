import SwiftUI

extension View {
    func menuPopoverSize() -> some View {
        frame(minWidth: 380, idealWidth: 430, maxWidth: 480, minHeight: 520, idealHeight: 660, maxHeight: 760)
    }
}

struct FeaturePlaceholderView: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(message))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
