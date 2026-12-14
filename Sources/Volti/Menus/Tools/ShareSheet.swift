import PDFKit
import SwiftUI

/// forScore's share sheet: one card per export format, each handing a file to the system share sheet.
struct ShareSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @State private var plainPDF: URL?

    var body: some View {
        if let score = tabs.active?.score {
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
                    if let plainPDF { card("PDF", score: score, url: plainPDF) } else { card("PDF", score: score, url: nil) }
                    card("Annotated PDF", score: score, url: app.store.fileURL(for: score), annotated: true)
                }
                .padding(.top, 36)
                .padding(.horizontal, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            }
            .task(id: score.sha256) { plainPDF = await Self.strippedCopy(of: app.store.fileURL(for: score), named: score.title) }
        }
    }

    private func card(_ title: String, score: Score, url: URL?, annotated: Bool = false) -> some View {
        VStack(spacing: 10) {
            if let url {
                ShareLink(item: url) { thumbnail(score) }.buttonStyle(.plain)
            } else {
                thumbnail(score).opacity(0.5)
            }
            Text(title).font(.system(size: 14)).foregroundStyle(Theme.panel.primaryText)
        }
        .accessibilityIdentifier("share.\(annotated ? "annotated" : "plain")")
    }

    private func thumbnail(_ score: Score) -> some View {
        PageThumbnail(score: score, page: 0, size: CGSize(width: 134, height: 173))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.system(size: 26)).foregroundStyle(Theme.panel.accent, Theme.page.paper)
                    .offset(x: 6, y: 6)
            }
    }

    private static func strippedCopy(of source: URL, named title: String) async -> URL? {
        await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: source) else { return nil }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                page.annotations.forEach(page.removeAnnotation)
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("share-plain", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("\(title).pdf")
            return document.write(to: url) ? url : nil
        }.value
    }
}
