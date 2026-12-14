import SwiftUI

/// forScore's text Format popover: size and colour choices applied live to one text box.
struct TextFormatView: View {
    let mark: AnnotationMark
    let annotations: AnnotationModel
    @State private var size: Double
    @State private var colour: String

    static let sizes: [Double] = [11, 12, 14, 16, 18, 20, 24, 32]
    static let colours: [RGBA] = [
        .black, RGBA(red: 0.5, green: 0.5, blue: 0.5), .red,
        RGBA(red: 0.95, green: 0.55, blue: 0.1), RGBA(red: 0.1, green: 0.6, blue: 0.2), .blue,
    ]

    init(mark: AnnotationMark, annotations: AnnotationModel) {
        self.mark = mark
        self.annotations = annotations
        _size = State(initialValue: mark.size)
        _colour = State(initialValue: mark.colour)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Size").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                ForEach(Self.sizes, id: \.self) { value in
                    Button("\(Int(value))") { apply(size: value, colour: colour) }
                        .buttonStyle(.bordered)
                        .tint(value == size ? .accentColor : .gray)
                        .accessibilityIdentifier("text.size.\(Int(value))")
                }
            }
            Text("Colour").font(.headline)
            HStack(spacing: 14) {
                ForEach(Self.colours, id: \.hex) { option in
                    Button { apply(size: size, colour: option.hex) } label: {
                        Circle().fill(option.color).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: option.hex == colour ? 3 : 0).padding(-4))
                    }
                    .accessibilityIdentifier("text.colour.\(option.hex)")
                }
            }
            Button("Make Default Style") { TextStyleDefaults.save(size: size, colour: colour) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("text.makeDefault")
        }
        .padding(20)
        .frame(width: 300)
    }

    private func apply(size: Double, colour: String) {
        self.size = size
        self.colour = colour
        annotations.restyleMark(current, size: size, colour: RGBA(hex: colour))
    }

    private var current: AnnotationMark {
        annotations.marks.first { $0.id == mark.id } ?? mark
    }
}

@MainActor
enum TextStyleDefaults {
    private static let sizeKey = "annotation.text.size"
    private static let colourKey = "annotation.text.colour"

    static var size: Double {
        let stored = UserDefaults.standard.double(forKey: sizeKey)
        return stored > 0 ? stored : 26
    }

    static var colour: RGBA {
        UserDefaults.standard.string(forKey: colourKey).map(RGBA.init(hex:)) ?? .black
    }

    static func save(size: Double, colour: String) {
        UserDefaults.standard.set(size, forKey: sizeKey)
        UserDefaults.standard.set(colour, forKey: colourKey)
    }
}
