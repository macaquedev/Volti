import SwiftUI

struct BrushEditor: View {
    let annotations: AnnotationModel
    @State private var draft: AnnotationPreset
    @State private var confirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    init(preset: AnnotationPreset, annotations: AnnotationModel) {
        self.annotations = annotations
        _draft = State(initialValue: preset)
    }

    private var preview: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width * 0.16, y: size.height * 0.5))
            path.addCurve(
                to: CGPoint(x: size.width * 0.84, y: size.height * 0.5),
                control1: CGPoint(x: size.width * 0.46, y: -size.height * 0.22),
                control2: CGPoint(x: size.width * 0.54, y: size.height * 1.22))
            context.stroke(path, with: .color(draft.colour.color), style: StrokeStyle(lineWidth: draft.previewWidth, lineCap: .round))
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
            PercentageSlider(title: "Brush Style", value: $draft.brushSize, id: "annotation.brush.size")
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
                InkColourWell(colour: $draft.colour)
            }
            .frame(height: 47)
            Divider().padding(.bottom, 7)
            InkControls(colour: $draft.colour)
            Divider().padding(.top, 10)
            Toggle("Overlay", isOn: $draft.overlay)
                .frame(height: 46)
                .disabled(draft.colour.alpha >= 1)
            Spacer(minLength: 0)
            actions.padding(.bottom, 10)
        }
        .padding(.horizontal, 12)
        .font(.system(size: 13, weight: .semibold))
        .tint(Theme.annotationBar.accent)
        .frame(width: 240, height: 628)
        .presentationCompactAdaptation(.popover)
        .onChange(of: draft) { _, updated in annotations.update(updated) }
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
