import SwiftUI

struct AlphabetIndexStrip: View {
    let letters: [String]
    let onSelect: (String) -> Void

    private static let letterHeight: CGFloat = 24

    var body: some View {
        GeometryReader { proxy in
            let height = min(Self.letterHeight, proxy.size.height / CGFloat(max(letters.count, 1)))
            let total = height * CGFloat(letters.count)
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: height)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard !letters.isEmpty else { return }
                    let fraction = max(0, min(0.999, value.location.y / total))
                    onSelect(letters[Int(fraction * Double(letters.count))])
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 22)
        .foregroundStyle(PanelPalette.accent)
        .accessibilityIdentifier("menu.indexStrip")
    }
}
