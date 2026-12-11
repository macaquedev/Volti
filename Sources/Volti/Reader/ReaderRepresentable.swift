import SwiftUI

struct ReaderRepresentable: UIViewControllerRepresentable {
    let model: ReaderModel
    let renderer: PageRenderer

    func makeUIViewController(context: Context) -> ReaderViewController {
        ReaderViewController(model: model, renderer: renderer)
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {}
}
