import AVFoundation
import Observation

/// Private imports and recordings. Shared tracks stay in Documents.
enum AudioLibrary {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Audio", isDirectory: true)
    }

    static func url(for filename: String) -> URL { directory.appendingPathComponent(filename) }
}

@MainActor
@Observable
final class AudioPreviewPlayer {
    private(set) var isPlaying = false
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ url: URL) {
        if isPlaying {
            stop()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            let player = try AVAudioPlayer(contentsOf: url)
            player.play()
            self.player = player
            isPlaying = true
        } catch {
            DebugLog.write("audio preview failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }
}
