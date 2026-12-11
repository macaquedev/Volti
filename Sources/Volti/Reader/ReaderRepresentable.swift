import SwiftUI

struct ReaderRepresentable: UIViewControllerRepresentable {
    let model: ReaderModel
    let renderer: PageRenderer
    let options: ViewingOptions

    func makeUIViewController(context: Context) -> ReaderViewController {
        ReaderViewController(model: model, renderer: renderer, options: options)
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {
        controller.apply(options: options)
    }
}
