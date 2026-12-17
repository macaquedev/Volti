import SwiftUI

struct ShareDelivery {
    enum Content: Sendable {
        case file(ExportedFile)
        case text(String)

        func discard() {
            if case .file(let file) = self { file.discard() }
        }
    }

    let content: Content
    let print: Bool
}

/// The owner outlives the animated panel, so a receiving app can finish reading
/// the private file after the sheet has disappeared.
struct ShareDeliveryPresenter: UIViewControllerRepresentable {
    @Binding var delivery: ShareDelivery?
    @Environment(AppModel.self) private var app

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ presenter: UIViewController, context: Context) {
        guard let request = delivery, presenter.presentedViewController == nil,
              context.coordinator.active == nil else { return }
        let state = context.coordinator
        state.active = request.content
        let finish: @MainActor (Error?) -> Void = { error in
            if let error { app.errorMessage = error.localizedDescription }
            state.active?.discard()
            state.active = nil
            delivery = nil
        }
        if request.print {
            let controller = UIPrintInteractionController.shared
            switch request.content {
            case .file(let file):
                controller.printingItem = file.url
            case .text(let text):
                let formatter = UISimpleTextPrintFormatter(text: text)
                formatter.perPageContentInsets = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)
                controller.printFormatter = formatter
            }
            if !controller.present(animated: true, completionHandler: { _, _, error in finish(error) }) {
                finish(PDFError("The print preview could not be opened."))
            }
        } else {
            let item: Any
            switch request.content {
            case .file(let file): item = file.url
            case .text(let string): item = string
            }
            let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
            controller.overrideUserInterfaceStyle = context.environment.panelStyle
            let view: UIView = presenter.view.window ?? presenter.view
            controller.popoverPresentationController?.sourceView = view
            controller.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            controller.popoverPresentationController?.permittedArrowDirections = []
            controller.completionWithItemsHandler = { _, _, _, error in finish(error) }
            presenter.present(controller, animated: true)
        }
    }

    final class Coordinator {
        var active: ShareDelivery.Content?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
}
