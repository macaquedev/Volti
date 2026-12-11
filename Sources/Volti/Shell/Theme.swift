import SwiftUI

extension Color {
    static let openScoreAccent = Color(red: 0.12, green: 0.64, blue: 0.78)
}

struct ChromeCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }
}

extension View {
    func chromeCapsule() -> some View { modifier(ChromeCapsule()) }
}
