import SwiftUI

struct ReaderView: View {
    @Environment(AppModel.self) private var app
    @Environment(FaceGestureEngine.self) private var faceEngine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: ReaderModel?

    let score: Score

    var body: some View {
        ZStack {
            if let model, let renderer = model.renderer {
                ReaderRepresentable(model: model, renderer: renderer).ignoresSafeArea()
                if model.isOverlayVisible {
                    ReaderOverlay(model: model, faceEngine: faceEngine) { dismiss() }
                        .transition(.opacity)
                }
            } else if model != nil {
                ContentUnavailableView("Cannot open this PDF", systemImage: "exclamationmark.triangle")
                    .overlay(alignment: .topLeading) { Button("Close") { dismiss() }.padding() }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: model?.isOverlayVisible)
        .background(.black)
        .statusBarHidden()
        .sheet(isPresented: Binding(
            get: { model?.isShowingFaceSettings ?? false },
            set: { model?.isShowingFaceSettings = $0; model?.reclaimKeyboardFocus() }
        )) {
            NavigationStack { FaceGestureSettingsView() }
        }
        .onAppear(perform: setUp)
        .onDisappear {
            faceEngine.setReaderVisible(false)
            model?.pageSaver?.flush()
        }
        .onChange(of: scenePhase) { _, phase in
            faceEngine.setReaderVisible(phase == .active)
        }
    }

    private func setUp() {
        guard model == nil else {
            faceEngine.setReaderVisible(true)
            return
        }
        let newModel = ReaderModel(score: score, url: app.store.fileURL(for: score))
        if let id = score.id {
            let store = app.store
            newModel.pageSaver = PageSaver { page in try? await store.saveLastPage(page, for: id) }
            newModel.onPageChange = { [weak newModel] page in newModel?.pageSaver?.schedule(page) }
        }
        faceEngine.onTurn = { [weak newModel] direction in newModel?.turn(direction) }
        model = newModel
        faceEngine.setReaderVisible(true)
    }
}
