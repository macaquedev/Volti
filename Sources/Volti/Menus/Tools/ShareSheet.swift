import PencilKit
import SwiftUI

struct ShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(\.displayScale) private var displayScale
    let score: Score
    @Binding var delivery: PDFDelivery?
    @State private var printing = false
    @State private var preparing: Format?
    @State private var preview: UIImage?

    private enum Format: String, CaseIterable {
        case plain = "PDF", annotated = "Annotated PDF"

        var id: String { self == .plain ? "share.plain" : "share.annotated" }
    }

    private let size = CGSize(width: 134, height: 175)
    private var actionTitle: String { printing ? "Print" : "Share" }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("\(actionTitle) “\(score.title)”")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 98)
                HStack {
                    HStack(spacing: 0) {
                        mode(false, symbol: "square.and.arrow.up")
                        mode(true, symbol: "printer")
                    }
                    .background(Theme.panel.selectedRow, in: Capsule())
                    Spacer()
                    CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                        .accessibilityIdentifier("menu.tool.close")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 64)
            HStack(alignment: .top, spacing: 0) {
                ForEach(Format.allCases, id: \.self) { format in
                    Button { export(format) } label: {
                        VStack(spacing: 12) {
                            PageThumbnail(score: score, page: 0, size: size)
                                .overlay {
                                    if format == .annotated, let preview { Image(uiImage: preview) }
                                    if preparing == format { ProgressView().tint(.black) }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .shadow(color: Theme.shadow.opacity(0.15), radius: 5)
                            Text(format.rawValue).font(.system(size: 14))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(format.id)
                    .accessibilityHint(format == .annotated ? "Export a PDF with editable annotations" : "Export the original PDF")
                    .frame(maxWidth: .infinity)
                }
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
            .padding(.horizontal, 6)
            .padding(.top, 32)
            Spacer()
        }
        .disabled(preparing != nil || delivery != nil)
        .task(id: score.id) { await loadPreview() }
    }

    private func mode(_ print: Bool, symbol: String) -> some View {
        Button { printing = print } label: {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .frame(width: 44, height: 44)
                .background(printing == print ? Theme.panel.card : .clear, in: Circle().inset(by: 3))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(print ? "Print" : "Share")
        .accessibilityAddTraits(printing == print ? .isSelected : [])
    }

    private func loadPreview() async {
        guard let id = score.id, let snapshot = try? await AnnotationStore(dbQueue: app.store.dbQueue).load(scoreID: id) else { return }
        let contents = snapshot.layers.compactMap { layer -> LayerContent? in
            guard layer.isVisible, let id = layer.id, layer.isScoreLayer || layer.page == 0 else { return nil }
            let key = DrawingKey(layerID: id, page: 0)
            return LayerContent(
                image: snapshot.images[key].flatMap { RasterImage.decode($0) },
                drawing: snapshot.drawings[key].flatMap { try? PKDrawing(data: $0) },
                marks: snapshot.marks.filter { $0.layerID == id && $0.page == 0 })
        }
        preview = AnnotationRenderer.image(of: contents, size: size, scale: displayScale)
    }

    private func export(_ format: Format) {
        guard preparing == nil else { return }
        preparing = format
        Task {
            defer { preparing = nil }
            do {
                let file = try await app.store.exportPDF([score], named: score.title, annotated: format == .annotated)
                delivery = PDFDelivery(file: file, print: printing)
                if !printing { shell.dismissPanel() }
            } catch { app.errorMessage = error.localizedDescription }
        }
    }
}

struct ScoreShareButton: View {
    let score: Score
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button("Share", systemImage: "square.and.arrow.up") {
            shell.present(.share(score), keepingMenu: true)
        }
    }
}
