import SwiftUI

struct ReaderRepresentable: UIViewControllerRepresentable {
    let model: ReaderModel
    let renderer: PageRenderer
    @AppStorage(SettingsKeys.largeLinks) private var largeLinks = false
    @AppStorage(SettingsKeys.contextualMenus) private var contextualMenus = true
    let options: ViewingOptions

    private var resolvedOptions: ViewingOptions {
        var result = options
        result.largeLinks = largeLinks
        result.contextualMenus = contextualMenus
        return result
    }

    let reservesTitleBar: Bool

    func makeUIViewController(context: Context) -> ReaderViewController {
        let controller = ReaderViewController(model: model, renderer: renderer, options: resolvedOptions)
        controller.apply(reservesTitleBar: reservesTitleBar, animated: false)
        return controller
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {
        controller.apply(options: resolvedOptions)
        let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
        controller.apply(reservesTitleBar: reservesTitleBar, animated: animated)
    }
}
