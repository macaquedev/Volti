import SwiftUI

/// Move one box without changing the layer being edited.
struct TextLayerPicker: View {
    let mark: AnnotationMark
    let annotations: AnnotationModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Layers").font(.headline)
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                            .foregroundStyle(.primary)
                            .background(.primary.opacity(0.08), in: Circle())
                            .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("annotation.text.layers.close")
                    .padding(.leading, 10)
                    Spacer()
                }
            }
            .frame(height: 64)
            Divider().padding(.horizontal, 16)
            ScrollView {
                VStack(spacing: 0) {
                    row(annotations.pdfLayer)
                    ForEach(annotations.scoreLayers + annotations.pageLayers(mark.page)) { layer in row(layer) }
                }
            }
        }
        .background(.black.opacity(0.17))
        .preferredColorScheme(Theme.panelScheme)
    }

    @ViewBuilder private func row(_ layer: AnnotationLayer?) -> some View {
        Button {
            annotations.assignText(mark, to: layer)
            dismiss()
        } label: {
            HStack {
                Text(layer?.name ?? "PDF").foregroundStyle(.primary)
                Spacer()
                if layer?.id == mark.layerID {
                    Image(systemName: "checkmark").foregroundStyle(Theme.panel.accent)
                }
            }
            .frame(height: 52)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Divider().padding(.horizontal, 16)
    }
}
