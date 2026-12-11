import SwiftUI

struct SeekBar: View {
    let model: ReaderModel
    @Environment(LibraryModel.self) private var library
    @Environment(ViewingSettings.self) private var settings
    @State private var scrubValue = 0.0
    @State private var isScrubbing = false

    private var lastIndex: Double { Double(max(1, model.pageCount - 1)) }
    private var displayedPage: Int { isScrubbing ? Int(scrubValue.rounded()) : model.currentPage }

    private var floatingLabel: String {
        let page = displayedPage
        let bookmark = library.bookmarks(for: model.score.id).first { $0.startPage == page }
        return bookmark.map { "\($0.title) · p. \(page + 1)" } ?? "p. \(page + 1) of \(model.pageCount)"
    }

    private var upNextTitle: String? {
        guard settings.upNext, model.currentPage >= model.pageCount - 1 else { return nil }
        return model.nextInQueue?.title
    }

    var body: some View {
        VStack(spacing: 6) {
            if isScrubbing {
                Text(floatingLabel)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .transition(.opacity)
            } else if let upNextTitle {
                Text("Up next: \(upNextTitle)")
                    .font(.footnote)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
            }
            if model.pageCount > 1 {
                Slider(value: $scrubValue, in: 0...lastIndex, step: 1) { editing in
                    isScrubbing = editing
                }
                .accessibilityIdentifier("seekbar.slider")
                .padding(.horizontal, 18).padding(.vertical, 6)
                .chromeCapsule()
                .padding(.horizontal, 24)
            }
        }
        .padding(.bottom, 10)
        .onAppear { scrubValue = Double(model.currentPage) }
        .onChange(of: model.currentPage) { _, page in if !isScrubbing { scrubValue = Double(page) } }
        .onChange(of: scrubValue) { _, value in
            if isScrubbing { model.jump(Int(value.rounded())) }
        }
        .animation(.easeOut(duration: 0.12), value: isScrubbing)
    }
}
