import SwiftUI

struct AlphabetIndexStrip: View {
    let letters: [String]
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter)
                        .font(.caption2.bold())
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard !letters.isEmpty else { return }
                    let fraction = max(0, min(0.999, value.location.y / proxy.size.height))
                    onSelect(letters[Int(fraction * Double(letters.count))])
                }
            )
        }
        .frame(width: 22)
        .foregroundStyle(.tint)
    }
}
