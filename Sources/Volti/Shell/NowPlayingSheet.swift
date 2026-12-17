import SwiftUI

/// forScore's Now Playing: the scores the reader is currently flipping through.
struct NowPlayingSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let active = tabs.active?.queue
        let entries = active.flatMap { $0.entries.isEmpty ? nil : $0.entries } ??
            library.scoresByTitle.map { PlaybackQueue<Score>.Entry(item: $0, setlistItemID: nil) }
        NavigationStack {
            List(Array(entries.enumerated()), id: \.offset) { position, entry in
                let score = entry.item
                Button {
                    guard tabs.placeholderTitle == nil,
                          let selected = PlaybackQueue(entries: entries, at: position, setlistOrder: active?.setlistOrder)
                    else { return }
                    let playback: PlaybackQueue<Score>?
                    if let cursor = selected.setlistPlayback {
                        playback = cursor.refreshed(from: library.scoresByID, items: library.setlistItems)?.scoreQueue
                    } else {
                        playback = selected.refreshed(playing: score, from: library.scoresByID)
                    }
                    guard let playback else { return }
                    app.open(playback.current, playback: playback)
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
