import SwiftUI

struct ReaderOverlay: View {
    let model: ReaderModel
    let faceEngine: FaceGestureEngine
    let onClose: () -> Void
    @State private var sliderValue = 0.0
    @State private var isScrubbing = false

    var body: some View {
        VStack {
            topBar
            Spacer().allowsHitTesting(false)
            bottomBar
        }
        .onAppear { sliderValue = Double(model.currentPage) }
        .onChange(of: model.currentPage) { _, page in
            if !isScrubbing { sliderValue = Double(page) }
        }
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            Button("Library", systemImage: "chevron.left", action: onClose)
            Spacer()
            Text(model.score.title).font(.headline).lineLimit(1)
            Spacer()
            if FaceGestureEngine.isSupported {
                Button("Face gestures", systemImage: faceEngine.settings.isEnabled ? "face.smiling.inverse" : "face.smiling") {
                    faceEngine.update { $0.isEnabled.toggle() }
                }
                Button("Face gesture settings", systemImage: "slider.horizontal.3") {
                    model.isShowingFaceSettings = true
                }
            }
        }
        .labelStyle(.iconOnly)
        .padding()
        .background(.regularMaterial)
    }

    private var bottomBar: some View {
        HStack {
            Text("\(Int(sliderValue.rounded()) + 1) / \(model.pageCount)")
                .monospacedDigit()
                .frame(minWidth: 70)
            if model.pageCount > 1 {
                Slider(value: $sliderValue, in: 0...Double(model.pageCount - 1), step: 1) { editing in
                    isScrubbing = editing
                    if !editing { model.jump(Int(sliderValue.rounded())) }
                }
            }
        }
        .padding()
        .background(.regularMaterial)
    }
}
