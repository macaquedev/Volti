import SwiftUI

struct ShapeGlyph: View {
    let shape: AnnotationShape
    var tint: Color = .primary
    let lineWidth: CGFloat

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.addLines(shape.glyphOutline(in: size))
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

struct ShapesPanel: View {
    let annotations: AnnotationModel
    let preset: AnnotationPreset

    var body: some View {
        VStack(spacing: 10) {
            Text("Shapes")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .overlay(alignment: .trailing) {
                    Button { annotations.showsToolPanel = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 20, weight: .medium))
                            .frame(width: 44, height: 44)
                            .background(.thinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("annotation.shapePanel.close")
                    .padding(.trailing, 10)
                }
                .padding(.top, 4)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AnnotationShape.allCases) { shape in row(shape) }
                }
                .padding(.bottom, 52)
            }
            .overlay(alignment: .bottom) {
                PercentageSlider(title: "Shapes", value: size, id: "annotation.shape.size")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.horizontal, 10)
            }
        }
    }

    private func row(_ shape: AnnotationShape) -> some View {
        HStack(spacing: 0) {
            Button { update { $0.shape = shape } } label: {
                HStack(spacing: 24) {
                    ShapeGlyph(shape: shape, lineWidth: 0.5)
                        .frame(width: 26, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 20)
                        .opacity(preset.shape == shape ? 1 : 0)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 27)
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shape.title)
            .accessibilityAddTraits(preset.shape == shape ? .isSelected : [])
            .accessibilityIdentifier("annotation.shape.\(shape.rawValue)")
            InkColourWell(colour: colour(for: shape), supportsOpacity: false)
                .frame(width: 44, height: 44)
                .accessibilityLabel("\(shape.title) colour")
                .accessibilityIdentifier("annotation.shape.\(shape.rawValue).colour")
                .padding(.trailing, 16)
        }
        .frame(height: 52)
    }

    // Read the latest preset before each write. A colour picker can outlive its selected row.
    private func update(_ edit: (inout AnnotationPreset) -> Void) {
        guard var current = annotations.selectedPreset, current.id == preset.id else { return }
        let original = current
        edit(&current)
        if current != original { annotations.update(current) }
    }

    private func colour(for shape: AnnotationShape) -> Binding<RGBA> {
        Binding(get: { preset.colour(for: shape) }, set: { colour in
            update { $0.shapeColours[shape.rawValue] = colour }
        })
    }

    private var size: Binding<Double> {
        Binding(get: { AnnotationShape.value(forWidth: preset.width) }, set: { setting in
            update { $0.width = AnnotationShape.width(setting) }
        })
    }
}
