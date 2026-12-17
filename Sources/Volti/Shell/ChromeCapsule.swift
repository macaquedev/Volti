import SwiftUI

struct ChromeCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: Capsule())
                .shadow(color: Theme.shadow.opacity(0.08), radius: 8, y: 2)
        } else {
            content
                .background(Theme.chrome.capsule, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.chrome.capsuleOutline))
                .shadow(color: Theme.shadow.opacity(0.15), radius: 8, y: 2)
        }
    }
}

extension View {
    func chromeCapsule() -> some View { modifier(ChromeCapsule()) }
}

/// A minim (half note) glyph: an open, tilted oval head with a stem rising from its right side.
struct HalfNoteShape: Shape {
    let weight: IconWeight

    func path(in rect: CGRect) -> Path {
        let bold = weight == .bold
        let headWidth = rect.width - (bold ? 0 : 0.5)
        let headHeight = headWidth * 0.75
        let headCentre = CGPoint(x: rect.midX, y: rect.maxY - (bold ? 6 : 5))
        let tilt = CGAffineTransform(translationX: headCentre.x, y: headCentre.y).rotated(by: -26 * .pi / 180)
        var path = Path()
        path.addEllipse(in: CGRect(x: -headWidth / 2, y: -headHeight / 2, width: headWidth, height: headHeight), transform: tilt)
        let stemX = headCentre.x + headWidth / 2 - 0.25
        path.move(to: CGPoint(x: stemX, y: headCentre.y - headHeight * 0.25))
        path.addLine(to: CGPoint(x: stemX, y: rect.minY))
        return path
    }
}
