import SwiftUI

enum ExternalDragDrop {
    static let key = "setting.dragDrop"

    // Transfer representations run outside the view hierarchy at drag time.
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

private struct ExternalDragDropView<Base: View, Enabled: View>: View {
    @AppStorage(ExternalDragDrop.key) private var isEnabled = true
    let base: Base
    let transform: (Base) -> Enabled

    var body: some View {
        if isEnabled { transform(base) } else { base }
    }
}

extension View {
    /// Attach system file drag or drop handlers only while enabled. Keep local
    /// reordering, context menus and explicit Share actions outside this block.
    func externalDragDrop<Enabled: View>(_ transform: @escaping (Self) -> Enabled) -> some View {
        ExternalDragDropView(base: self, transform: transform)
    }
}
