import SwiftUI

struct AlphabetIndexStrip: View {
    let letters: [String]
    var letterHeight: CGFloat = 18
    var fontSize: CGFloat = 10
    var abbreviates = false
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let capacity = abbreviates ? Int(proxy.size.height / letterHeight) : nil
            let layout = AlphabetIndexLayout(letters, capacity: capacity)
            let height = min(letterHeight, proxy.size.height / CGFloat(max(layout.count, 1)))
            VStack(spacing: 0) {
                ForEach(0..<layout.count, id: \.self) { slot in
                    Text(layout.label(at: slot))
                        .font(.system(size: fontSize, weight: .semibold))
                        .frame(width: 22, height: height)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard height > 0, let letter = layout.letter(at: value.location.y / height) else { return }
                    onSelect(letter)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 22)
        .foregroundStyle(Theme.panel.accent)
        .accessibilityIdentifier("menu.indexStrip")
    }
}
