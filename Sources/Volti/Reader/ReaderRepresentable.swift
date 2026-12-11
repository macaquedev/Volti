import SwiftUI

struct ReaderRepresentable: UIViewControllerRepresentable {
    let model: ReaderModel
    let renderer: PageRenderer
    let options: ViewingOptions
    let reservesTitleBar: Bool

    func makeUIViewController(context: Context) -> ReaderViewController {
        let controller = ReaderViewController(model: model, renderer: renderer, options: options)
        controller.apply(reservesTitleBar: reservesTitleBar, animated: false)
        return controller
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {
        controller.apply(options: options)
        let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        controller.apply(reservesTitleBar: reservesTitleBar, animated: animated)
    }
}
