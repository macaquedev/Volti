import SwiftUI

extension View {
    /// A tappable row that VoiceOver, Switch Control and the debug remote can activate too.
    func rowAction(_ action: @escaping () -> Void) -> some View {
        onTapGesture(perform: action)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
