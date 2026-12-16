import SwiftUI

struct PDFDelivery {
    let file: ExportedPDF
    let print: Bool
}

/// Hosted outside the animated panel so that dismissing the panel never dismisses
/// the system controller. Retain a private export until the receiving app is done.
struct PDFDeliveryPresenter: UIViewControllerRepresentable {
    @Binding var delivery: PDFDelivery?
    @Environment(AppModel.self) private var app

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ presenter: UIViewController, context: Context) {
        guard let request = delivery, presenter.presentedViewController == nil,
              context.coordinator.active == nil else { return }
        let state = context.coordinator
        state.active = request.file
        let finish: @MainActor (Error?) -> Void = { error in
            if let error { app.errorMessage = error.localizedDescription }
            state.active?.discard()
            state.active = nil
            delivery = nil
        }
        if request.print {
            let controller = UIPrintInteractionController.shared
            controller.printingItem = request.file.url
            controller.present(animated: true) { _, _, error in finish(error) }
        } else {
            let controller = UIActivityViewController(activityItems: [request.file.url], applicationActivities: nil)
            controller.overrideUserInterfaceStyle = Theme.panelScheme == .dark ? .dark : .light
            let view: UIView = presenter.view.window ?? presenter.view
            controller.popoverPresentationController?.sourceView = view
            controller.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            controller.popoverPresentationController?.permittedArrowDirections = []
            controller.completionWithItemsHandler = { _, _, _, error in finish(error) }
            presenter.present(controller, animated: true)
        }
    }

    final class Coordinator {
        var active: ExportedPDF?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
}
