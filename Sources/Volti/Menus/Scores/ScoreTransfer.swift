import SwiftUI
import UniformTypeIdentifiers

/// Local drags refer to the existing library record. Other apps receive a PDF copy.
struct ScoreTransfer: Codable, Transferable {
    let scoreID: Int64?
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "org.volti.library-score"))
            .visibility(.ownProcess)
        FileRepresentation(exportedContentType: .pdf) { item in
            SentTransferredFile(item.url)
        }
    }
}

extension View {
    func scoreContextMenu<Actions: View>(for score: Score, url: URL, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        draggable(ScoreTransfer(scoreID: score.id, url: url))
            .pageContextMenu(score: score, page: score.coverPage, actions: actions)
    }

    @ViewBuilder
    func pageContextMenu<Actions: View>(score: Score?, page: Int, @ViewBuilder actions: @escaping () -> Actions) -> some View {
        if let score {
            contextMenu(menuItems: actions) {
                PageThumbnail(score: score, page: page, size: CGSize(width: 300, height: 390))
            }
        } else {
            contextMenu(menuItems: actions)
        }
    }
}

extension ScoreTransfer {
    @MainActor func resolve(in app: AppModel) -> Score? {
        guard let score = app.library.score(id: scoreID), app.store.fileURL(for: score) == url else { return nil }
        return score
    }
}
