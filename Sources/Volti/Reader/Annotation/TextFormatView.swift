import SwiftUI

/// forScore's text Format popover: font, style, size and colour applied live to one text box.
struct TextFormatView: View {
    let mark: AnnotationMark?
    var onDefaultsChange: () -> Void = {}
    let annotations: AnnotationModel
    @State private var family: String
    @State private var style: String
    @State private var size: Double
    @State private var colour: String

    static let sizes: [Double] = [11, 12, 14, 16, 18, 20, 24, 32]
    static let colours: [RGBA] = [
        .black, RGBA(red: 0.5, green: 0.5, blue: 0.5), .red,
        RGBA(red: 0.95, green: 0.55, blue: 0.1), RGBA(red: 0.1, green: 0.6, blue: 0.2), .blue,
    ]

    private static func nearestSize(toUnits units: Double) -> Double {
        let points = units / TextStyleDefaults.unitsPerPoint
        return sizes.min { abs($0 - points) < abs($1 - points) } ?? 16
    }

    init(mark: AnnotationMark?, annotations: AnnotationModel, onDefaultsChange: @escaping () -> Void = {}) {
        self.mark = mark
        self.annotations = annotations
        self.onDefaultsChange = onDefaultsChange
        _family = State(initialValue: mark?.fontFamily ?? TextStyleDefaults.family)
        _style = State(initialValue: mark?.fontStyle ?? TextStyleDefaults.style)
        _size = State(initialValue: Self.nearestSize(toUnits: mark?.size ?? TextStyleDefaults.size))
        _colour = State(initialValue: mark?.colour ?? TextStyleDefaults.colour.hex)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                Picker("Font", selection: $family) {
                    ForEach(TextFont.families, id: \.self) { name in
                        Text(name).font(Font(TextFont.font(family: name, style: TextFont.defaultStyle, size: 17))).tag(name)
                    }
                }
                .pickerStyle(.wheel)
                .frame(width: 180)
                .accessibilityIdentifier("text.family")
                Picker("Style", selection: $style) {
                    ForEach(TextFont.styles(of: family), id: \.self) { name in Text(name).tag(name) }
                }
                .pickerStyle(.wheel)
                .frame(width: 130)
                .accessibilityIdentifier("text.style")
                Picker("Size", selection: $size) {
                    ForEach(Self.sizes, id: \.self) { value in Text("\(Int(value))").tag(value) }
                }
                .pickerStyle(.wheel)
                .frame(width: 50)
                .accessibilityIdentifier("text.size")
            }
            .frame(height: 140)
            .onChange(of: family) { _, newFamily in
                if !TextFont.styles(of: newFamily).contains(style) { style = TextFont.styles(of: newFamily).first ?? TextFont.defaultStyle }
                apply()
            }
            .onChange(of: style) { _, _ in apply() }
            .onChange(of: size) { _, _ in apply() }
            HStack(spacing: 14) {
                ForEach(Self.colours, id: \.hex) { option in
                    Button { colour = option.hex; apply() } label: {
                        Circle().fill(option.color).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: option.hex == colour ? 3 : 0).padding(-4))
                    }
                    .accessibilityIdentifier("text.colour.\(option.hex)")
                }
            }
            Button("Make Default Style") { TextStyleDefaults.save(size: size, colour: colour, family: family, style: style) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("text.makeDefault")
        }
        .padding(20)
        .frame(width: 400)
    }

    private func apply() {
        guard let current else {
            TextStyleDefaults.save(size: size, colour: colour, family: family, style: style)
            onDefaultsChange()
            return
        }
        annotations.restyleMark(current, size: size * TextStyleDefaults.unitsPerPoint, colour: RGBA(hex: colour), family: family, style: style)
    }

    private var current: AnnotationMark? {
        guard let mark else { return nil }
        return annotations.marks.first { $0.id == mark.id } ?? mark
    }
}

@MainActor
enum TextStyleDefaults {
    /// forScore sizes text in PDF points; a letter page is 612 points wide.
    static let unitsPerPoint = Double(AnnotationSpace.width / AnnotationSpace.sheet.width)
    static let defaultPoints = 16.0
    private static let sizeKey = "annotation.text.points"
    private static let colourKey = "annotation.text.colour"
    private static let familyKey = "annotation.text.family"
    private static let styleKey = "annotation.text.style"

    static var size: Double {
        let stored = UserDefaults.standard.double(forKey: sizeKey)
        return (stored > 0 ? stored : defaultPoints) * unitsPerPoint
    }

    static var colour: RGBA {
        UserDefaults.standard.string(forKey: colourKey).map(RGBA.init(hex:)) ?? .black
    }

    static var family: String { UserDefaults.standard.string(forKey: familyKey) ?? TextFont.defaultFamily }
    static var style: String { UserDefaults.standard.string(forKey: styleKey) ?? TextFont.defaultStyle }

    static func save(size: Double, colour: String, family: String, style: String) {
        UserDefaults.standard.set(size, forKey: sizeKey)
        UserDefaults.standard.set(colour, forKey: colourKey)
        UserDefaults.standard.set(family, forKey: familyKey)
        UserDefaults.standard.set(style, forKey: styleKey)
    }
}
