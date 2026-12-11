import SwiftUI

extension Color {
    static let openScoreAccent = Color(red: 0.12, green: 0.64, blue: 0.78)
    static let utilityBlue = Color(red: 0.31, green: 0.69, blue: 0.89)
    static let panelBackground = Color(white: 0.12)
    static let panelControl = Color(white: 0.17)
    static let readerBackgroundLight = Color(white: 0.86)
}

struct ChromeCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: Capsule())
                .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        } else {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        }
    }
}

extension View {
    func chromeCapsule() -> some View { modifier(ChromeCapsule()) }
}

/// A minim (half note) glyph: an open, tilted oval head with a stem rising from its right side.
struct HalfNoteShape: Shape {
    func path(in rect: CGRect) -> Path {
        let headWidth = rect.width * 0.72
        let headHeight = rect.height * 0.3
        let headCentre = CGPoint(x: rect.minX + headWidth / 2 + rect.width * 0.02, y: rect.maxY - headHeight / 2 - rect.height * 0.02)
        let tilt = CGAffineTransform(translationX: headCentre.x, y: headCentre.y).rotated(by: -.pi / 9)
        var path = Path()
        path.addEllipse(in: CGRect(x: -headWidth / 2, y: -headHeight / 2, width: headWidth, height: headHeight), transform: tilt)
        let stemX = headCentre.x + headWidth / 2 * cos(.pi / 9) - 0.5
        path.move(to: CGPoint(x: stemX, y: headCentre.y - headHeight * 0.25))
        path.addLine(to: CGPoint(x: stemX, y: rect.minY))
        return path
    }
}
