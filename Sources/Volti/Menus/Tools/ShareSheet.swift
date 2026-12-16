import PDFKit
import SwiftUI

/// forScore's share sheet: one card per export format, each handing a file to the system share sheet.
struct ShareSheet: View {
    @Environment(AppModel.self) private var app
    let score: Score
    @Environment(ShellModel.self) private var shell
    @State private var plainPDF: URL?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("Share \u{201C}\(score.title)\u{201D}")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.panel.primaryText)
                    .lineLimit(1)
                Spacer()
            }
            .overlay(alignment: .trailing) {
                CircleIconButton(symbol: "xmark", label: "Close", action: shell.dismissPanel)
                    .accessibilityIdentifier("menu.tool.close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            HStack(alignment: .top, spacing: 96) {
                card("PDF", url: plainPDF)
                card("Annotated PDF", url: app.store.fileURL(for: score), annotated: true)
            }
            .padding(.top, 36)
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
        }
        .task(id: score.sha256) {
            do { plainPDF = try await PDFExport.make([app.store.fileURL(for: score)], named: score.title, annotated: false) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func card(_ title: String, url: URL?, annotated: Bool = false) -> some View {
        VStack(spacing: 10) {
            if let url {
                ShareLink(item: url) { thumbnail }.buttonStyle(.plain)
            } else {
                thumbnail.opacity(0.5)
            }
            Text(title).font(.system(size: 14)).foregroundStyle(Theme.panel.primaryText)
        }
        .accessibilityIdentifier("share.\(annotated ? "annotated" : "plain")")
    }

    private var thumbnail: some View {
        PageThumbnail(score: score, page: 0, size: CGSize(width: 134, height: 173))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 26)).foregroundStyle(Theme.panel.accent, Theme.page.paper)
                    .offset(x: 6, y: 6)
            }
    }
}

enum PDFExport {
    static func make(_ files: [URL], named title: String, annotated burnIn: Bool) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let name = title.replacingOccurrences(of: "/", with: "-")
            let output = PDFDocument()
            for file in files {
                guard let source = PDFDocument(url: file), source.pageCount > 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                for index in 0..<source.pageCount {
                    guard let page = source.page(at: index)?.copy() as? PDFPage else { throw CocoaError(.fileReadCorruptFile) }
                    if !burnIn { page.annotations.forEach(page.removeAnnotation) }
                    output.insert(page, at: output.pageCount)
                }
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name + ".pdf")
            guard output.write(to: url, withOptions: [.burnInAnnotationsOption: burnIn]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return url
        }.value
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
