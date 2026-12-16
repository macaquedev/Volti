import PencilKit
import SwiftUI

struct ShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(\.displayScale) private var displayScale
    let score: Score
    @Binding var delivery: PDFDelivery?
    @State private var printing = false
    @AppStorage("share.pdf.aspect") private var defaultAspect = PDFExportAspect.standard
    @State private var options: Format?
    @State private var preparing: Selection?
    private struct Selection: Equatable {
        let format: Format
        let pages: Range<Int>?
        let aspect: PDFExportAspect
    }
    @State private var preview: UIImage?

    private enum Format: String, CaseIterable {
        case plain = "PDF", annotated = "Annotated PDF"

        var id: String { self == .plain ? "share.plain" : "share.annotated" }
    }

    private let size = CGSize(width: 134, height: 175)
    private var actionTitle: String { printing ? "Print" : "Share" }

    var body: some View {
        NavigationStack {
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
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4)) {
                        ForEach(Format.allCases, id: \.self) { format in card(format) }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 34)
                }
            }
            .cardPage()
            .navigationDestination(item: $options) { format in
                PDFShareOptions(title: format.rawValue, action: actionTitle, annotated: format == .annotated,
                                pageCount: score.pageCount, defaultAspect: $defaultAspect) { pages, aspect in
                    preparing = Selection(format: format, pages: pages, aspect: aspect)
                }
            }
        }
        .disabled(preparing != nil || delivery != nil)
        .task(id: score.id) { await loadPreview() }
        .task(id: preparing) { if let preparing { await export(preparing) } }
    }

    private func card(_ format: Format) -> some View {
        VStack(spacing: 12) {
            Button { preparing = Selection(format: format, pages: nil, aspect: defaultAspect) } label: {
                PageThumbnail(score: score, page: 0, size: size)
                    .overlay {
                        if format == .annotated, let preview { Image(uiImage: preview) }
                        if preparing?.format == format { ProgressView().tint(.black) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: Theme.shadow.opacity(0.15), radius: 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(format.rawValue)
            .accessibilityIdentifier(format.id)
            .accessibilityHint(format == .annotated ? "Export a PDF with editable annotations" : "Export the original PDF")
            .overlay(alignment: .bottomTrailing) {
                Button { options = format } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.panel.accent)
                        .frame(width: 44, height: 44)
                        .background(Theme.page.paper, in: Circle())
                        .shadow(color: Theme.shadow.opacity(0.18), radius: 4)
                }
                .buttonStyle(.plain)
                .offset(x: 2, y: 3)
                .accessibilityLabel("\(format.rawValue) options")
                .accessibilityIdentifier(format.id + ".options")
            }
            Text(format.rawValue).font(.system(size: 14))
        }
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

    private func export(_ selection: Selection) async {
        defer { preparing = nil }
        do {
            let file = try await app.store.exportPDF(
                [score], named: score.title, annotated: selection.format == .annotated,
                pages: selection.pages, aspect: selection.aspect)
            guard !Task.isCancelled else { file.discard(); return }
            delivery = PDFDelivery(file: file, print: printing)
            if !printing { shell.dismissPanel() }
        } catch is CancellationError {
        } catch { app.errorMessage = error.localizedDescription }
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
