import SwiftUI

/// forScore's Now Playing: the scores the reader is currently flipping through.
struct NowPlayingSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    private var queue: [Score] {
        let current = tabs.active?.queue.items ?? []
        return current.isEmpty ? library.scoresByTitle : current
    }

    var body: some View {
        NavigationStack {
            List(Array(queue.enumerated()), id: \.offset) { position, score in
                Button {
                    app.open(score, queue: queue, position: position)
                    dismiss()
                } label: {
                    Text(score.title).foregroundStyle(Theme.chrome.text)
                }
                .accessibilityIdentifier("nowPlaying.row.\(score.title)")
            }
            .listStyle(.plain)
            .navigationTitle("Now Playing")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
