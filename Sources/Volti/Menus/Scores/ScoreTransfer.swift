import SwiftUI
import UniformTypeIdentifiers

/// Local drags refer to the existing library record. Other apps receive a PDF copy.
struct ScoreTransfer: Codable, Transferable {
    let scoreID: Int64?
    let source: PDFSource

    // Only the live drag can publish PDF bytes. A decoded local token
    // identifies a row for resolve(in:) and cannot reopen a file.
    private enum CodingKeys: CodingKey { case scoreID, source }
    private struct Drag {
        let score: Score
        let store: ScoreStore
    }
    private var drag: Drag?

    init(_ score: Score, in store: ScoreStore) {
        scoreID = score.id
        source = store.pdfSource(for: score)
        drag = Drag(score: score, store: store)
    }

    private func dragData() async throws -> Data {
        guard let drag else { throw CocoaError(.fileReadNoSuchFile) }
        return try await OriginalPDFBatch([drag.score], in: drag.store).files()[0].data
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "org.volti.library-score"))
            .visibility(.ownProcess)
        DataRepresentation(exportedContentType: .pdf) { item in
            try await item.dragData()
        }
        // Keep the own-process library reference for tabs and setlists.
        .exportingCondition { _ in ExternalDragDrop.isEnabled }
        .suggestedFileName { $0.drag?.score.exportPDFFilename ?? "Score.pdf" }
    }
}

extension ScoreStore {
    nonisolated func transfer(for score: Score) -> ScoreTransfer {
        ScoreTransfer(score, in: self)
    }
}

/// The system share panel only needs the PDF representation, never a local drag token.
private struct SharedPDF: Transferable {
    let filename: String
    let index: Int
    let batch: OriginalPDFBatch

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { item in
            try await item.batch.files()[item.index].data
        }
        .suggestedFileName { $0.filename }
    }
}

struct OriginalPDFShareLink: View {
    let scores: [Score]
    let store: ScoreStore

    var body: some View {
        let batch = OriginalPDFBatch(scores, in: store)
        let items = batch.filenames.enumerated().map { SharedPDF(filename: $1, index: $0, batch: batch) }
        ShareLink(items: items) { file in
            SharePreview(file.filename)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(scores.isEmpty)
    }
}

@MainActor
enum ScoreClipboard {
    private static var pending: Task<Void, Never>?

    static func copy(_ scores: [Score], in app: AppModel) {
        guard !scores.isEmpty else { return }
        pending?.cancel()
        let pasteboard = UIPasteboard.general
        let change = pasteboard.changeCount
        let batch = OriginalPDFBatch(scores, in: app.store)
        pending = Task {
            do {
                let files = try await batch.files()
                // A slow read must not replace a newer Copy in this or another app.
                guard !Task.isCancelled, pasteboard.changeCount == change else { return }
                pasteboard.itemProviders = files.map { file in
                    let provider = NSItemProvider()
                    provider.suggestedName = file.filename
                    provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier,
                                                        visibility: .all) { @Sendable completion in
                        completion(file.data, nil)
                        return nil
                    }
                    return provider
                }
            } catch {
                if !Task.isCancelled { app.errorMessage = error.localizedDescription }
            }
        }
    }
}

extension View {
    func scoreContextMenu<Actions: View>(for score: Score, in app: AppModel, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        draggable(app.store.transfer(for: score))
            .pageContextMenu(score: score, page: score.coverPage, in: app, actions: actions)
    }

    @ViewBuilder
    func pageContextMenu<Actions: View>(score: Score?, page: Int, in app: AppModel, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        if let score {
            contextMenu {
                actions().environment(app.shell).tint(Theme.panel.primaryText)
            } preview: {
                // UIKit hosts this thumbnail in a separate window. It cannot
                // inherit the observable app from the list's view hierarchy.
                PageThumbnail(score: score, page: page, size: CGSize(width: 232, height: 302), showsAnnotations: true)
                    .environment(app)
            }
        } else {
            contextMenu(menuItems: actions)
        }
    }
}

extension ScoreTransfer {
    @MainActor func resolve(in app: AppModel) -> Score? {
        guard let score = app.library.score(id: scoreID), app.store.pdfSource(for: score) == source else { return nil }
        return score
    }
}
