import SwiftUI

extension View {
    /// Apply to the reader before the sidebar inset, chrome dimmer and controls.
    func paperGradient() -> some View {
        modifier(PaperGradient())
    }
}

private struct PaperGradient: ViewModifier {
    @AppStorage(SettingsKeys.gradient) private var enabled = false
    @Environment(TabsModel.self) private var tabs

    func body(content: Content) -> some View {
        content.overlay {
            if enabled && (tabs.active != nil || tabs.placeholderTitle != nil) {
                // Two measured screen-relative ramps. Multiply preserves black ink
                // and lets the existing chrome dimmer shade the result independently.
                ZStack {
                    let edge = rgb(236, 235, 234)
                    let shoulder = rgb(251, 251, 251)
                    LinearGradient(colors: [edge, shoulder, .white, shoulder, edge],
                                   startPoint: .leading, endPoint: .trailing)
                        .blendMode(.multiply)
                    LinearGradient(colors: [.white, rgb(237, 237, 236), rgb(198, 197, 194)],
                                   startPoint: .top, endPoint: .bottom)
                        .blendMode(.multiply)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255)
    }
}
