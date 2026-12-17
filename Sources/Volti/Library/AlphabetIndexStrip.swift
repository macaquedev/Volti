import SwiftUI

/// Reserve a separate column for the index. When it overlaps a scroll view,
/// UIKit can redirect taps between letters to a nearby row or its Info button.
struct IndexedMenu<Content: View, Index: View>: View {
    let showsIndex: Bool
    @ViewBuilder let content: (_ trailingInset: CGFloat) -> Content
    @ViewBuilder let index: () -> Index

    var body: some View {
        let inset: CGFloat = showsIndex ? 20 : 0
        HStack(spacing: 0) {
            content(inset)
            if showsIndex {
                index().frame(width: inset, alignment: .trailing)
            }
        }
    }
}

struct MenuSectionIndex<Row: Identifiable>: View {
    let sections: [IndexedSection<Row>]
    let proxy: ScrollViewProxy
    let showsHeaders: Bool
    var dots = false
    var primary = false
    @Environment(AppModel.self) private var app

    var body: some View {
        AlphabetIndexStrip(letters: sections.map(\.letter), letterHeight: primary ? 24 : 18,
                           fontSize: primary ? 11 : 10, dots: dots) { title in
            if showsHeaders {
                proxy.scrollTo(title, anchor: .top)
            } else if let row = sections.first(where: { $0.letter == title })?.rows.first {
                proxy.scrollTo(row.id, anchor: .top)
            }
        }
        .padding(.top, primary ? (app.isSecondaryWindow ? 116 : 176) : 120)
        .padding(.bottom, primary ? 64 : 120)
        .padding(.trailing, 4)
    }
}

struct AlphabetIndexStrip: View {
    let letters: [String]
    var letterHeight: CGFloat = 18
    var fontSize: CGFloat = 10
    var abbreviates = false
    var dots = false
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { proxy in
            let capacity = abbreviates && !dots ? Int(proxy.size.height / letterHeight) : nil
            let layout = AlphabetIndexLayout(letters, capacity: capacity)
            let height = min(dots ? 19 : letterHeight, proxy.size.height / CGFloat(max(layout.count, 1)))
            VStack(spacing: 0) {
                ForEach(0..<layout.count, id: \.self) { slot in
                    Text(layout.label(at: slot, dots: dots))
                        .font(.system(size: fontSize, weight: .semibold))
                        .frame(width: 22, height: height)
                        .accessibilityLabel(layout.letter(at: CGFloat(slot) + 0.5) ?? "•")
                        .accessibilityAction {
                            if let letter = layout.letter(at: CGFloat(slot) + 0.5) { onSelect(letter) }
                        }
                }
            }
            .overlay {
                IndexTrackingSurface { y in
                    guard height > 0, let letter = layout.letter(at: y / height) else { return }
                    onSelect(letter)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 22)
        .foregroundStyle(Theme.panel.accent)
        .accessibilityIdentifier("menu.indexStrip")
    }
}

/// Track touches between labels as well as on their glyphs.
struct IndexTrackingSurface: UIViewRepresentable {
    let onMove: (CGFloat) -> Void

    func makeUIView(context: Context) -> Control {
        let control = Control()
        control.isAccessibilityElement = false
        return control
    }

    func updateUIView(_ control: Control, context: Context) { control.onMove = onMove }

    final class Control: UIControl {
        var onMove: ((CGFloat) -> Void)?

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            onMove?(touch.location(in: self).y)
            return true
        }

        override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            onMove?(touch.location(in: self).y)
            return true
        }
    }
}
