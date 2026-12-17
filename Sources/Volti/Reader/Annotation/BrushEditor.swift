import SwiftUI

struct BrushEditor: View {
    let preset: AnnotationPreset
    let annotations: AnnotationModel
    @State private var confirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    private var draft: AnnotationPreset {
        annotations.presets.first { $0.id == preset.id } ?? preset
    }

    private var binding: Binding<AnnotationPreset> {
        Binding(get: { draft }, set: { annotations.update($0) })
    }

    private var preview: some View {
        Canvas { context, size in
            let sample = BrushSize.Preview(value: draft.brushSize, in: size)
            var path = Path()
            path.move(to: sample.start)
            path.addQuadCurve(to: sample.centre, control: sample.firstControl)
            path.addQuadCurve(to: sample.end, control: sample.secondControl)
            context.stroke(path, with: .color(draft.colour.color),
                           style: StrokeStyle(lineWidth: sample.lineWidth, lineCap: .round))
        }
        .frame(height: 60)
        .background {
            Checkerboard(cell: 8, tint: .gray.opacity(0.22))
                .overlay(LinearGradient(colors: [.white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing))
        }
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.2), lineWidth: 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 5)
    }

    private var size: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Size")
            PercentageSlider(title: "Brush Style", value: binding.brushSize, id: "annotation.brush.size")
        }
        .frame(height: 48)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { confirmingDelete = true } label: { Image(systemName: "trash") }
                .disabled(annotations.presets.count <= 1)
                .accessibilityLabel("Delete Preset")
                .accessibilityIdentifier("annotation.brush.delete")
                .background {
                    PanelPrompt(isPresented: $confirmingDelete, title: "Are you sure?", action: "Delete",
                                destructive: true, style: .actionSheet) { _ in
                        annotations.remove(draft)
                        dismiss()
                    }
                }
            Button {
                annotations.duplicate(draft)
                dismiss()
            } label: { Image(systemName: "plus.square.on.square") }
                .accessibilityLabel("Duplicate Preset")
                .accessibilityIdentifier("annotation.brush.duplicate")
        }
        .buttonStyle(BrushActionStyle())
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Brush Style").font(.headline)
                .frame(maxWidth: .infinity).frame(height: 64)
            preview.padding(.top, 12)
            size.padding(.top, 11).padding(.bottom, 10)
            Divider()
            HStack {
                Text("Colour")
                Spacer()
                InkColourWell(colour: binding.colour)
            }
            .frame(height: 47)
            Divider().padding(.bottom, 7)
            InkControls(colour: binding.colour)
            Divider().padding(.top, 10)
            let opaque = draft.colour.alpha >= 1
            Toggle(isOn: binding.overlay) {
                Text("Overlay").opacity(opaque ? 0.4 : 1)
            }
            .frame(height: 46)
            .disabled(opaque)
            Spacer(minLength: 0)
            actions.padding(.bottom, 10)
        }
        .padding(.horizontal, 12)
        .font(.system(size: 13, weight: .semibold))
        .tint(Theme.annotationBar.accent)
        .frame(width: 240, height: 628)
        .presentationCompactAdaptation(.popover)
    }
}

private struct BrushActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 21))
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .background(.primary.opacity(configuration.isPressed ? 0.15 : 0.01), in: Circle())
            .overlay(Circle().stroke(.primary.opacity(0.14), lineWidth: 0.5))
            .contentShape(Circle())
    }
}
