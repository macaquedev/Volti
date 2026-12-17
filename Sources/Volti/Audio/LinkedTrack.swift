@preconcurrency import AVFoundation
@preconcurrency import MediaPlayer
import Foundation
import Observation

@MainActor
@Observable
final class LinkedTrack {
    let track: ScoreTrack
    let duration: Double
    let musicTitle: String?
    let musicArtist: String?
    private let file: AVAudioFile?
    private let music: MPMediaItem?
    private static weak var musicOwner: LinkedTrack?
    private var preparing = false
    private var awaitingStart: ContinuousClock.Instant?
    private var firstTick = false
    @ObservationIgnored private lazy var engine = AVAudioEngine()
    @ObservationIgnored private lazy var node = AVAudioPlayerNode()
    @ObservationIgnored private lazy var pitch = AVAudioUnitTimePitch()
    private let key: String
    private var origin = 0.0
    private var generation = 0
    private(set) var time = 0.0
    private(set) var playing = false
    var recordingTurns = false
    var error: String?
    // Windows keep independent playback clocks but write one settings record.
    // Propagate the complete value before another window edits a different field.
    private struct WindowPlayer { weak var player: LinkedTrack? }
    private static var windows: [WindowPlayer] = []

    var settings: PlaybackSettings {
        get { currentSettings }
        set {
            guard newValue != currentSettings else { return }
            newValue.save(forKey: key)
            for window in Self.windows where window.player?.key == key {
                window.player?.currentSettings = newValue
            }
        }
    }

    private var currentSettings: PlaybackSettings {
        didSet {
            guard playing else { return }
            if settings.speed != oldValue.speed || settings.pitchCents != oldValue.pitchCents { applyPitch() }
            if !recordingTurns, oldValue.range(duration: duration) != range { seek(time) }
        }
    }

    var usesSystemPlayer: Bool { file == nil }
    private var loop: ClosedRange<Double>? { recordingTurns ? nil : settings.loopRange(duration: duration) }
    var range: ClosedRange<Double> { loop ?? 0...duration }

    init(scoreID: Int64, track: ScoreTrack) throws {
        self.track = track
        key = LinkedTrackKey.settings(scoreID: scoreID, track: track)
        let item: MPMediaItem?
        let local: AVAudioFile?
        switch track {
        case .file, .document:
            item = nil
            local = try AVAudioFile(forReading: track.localURL())
        case .music(let id):
            let selected = try ScoreTrack.musicItem(id: id)
            item = selected
            if !UserDefaults.standard.bool(forKey: SettingsKeys.systemAudio),
               !selected.hasProtectedAsset, let url = selected.assetURL {
                local = try? AVAudioFile(forReading: url)
            } else {
                local = nil
            }
        }
        musicTitle = item?.title
        musicArtist = item?.artist
        music = item
        file = local
        let length = local.map { Double($0.length) / $0.processingFormat.sampleRate } ?? item?.playbackDuration ?? 0
        guard length.isFinite, length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        duration = length
        currentSettings = PlaybackSettings.load(forKey: key)
        Self.windows.removeAll { $0.player == nil }
        Self.windows.append(WindowPlayer(player: self))
    }

    private func applyPitch() {
        if usesSystemPlayer {
            guard let player = ownedPlayer, player.playbackState == .playing else { return }
            player.currentPlaybackRate = [0.5, 0.75, 1.0].contains(settings.speed) ? Float(settings.speed) : 1
        } else {
            pitch.rate = Float(settings.speed)
            pitch.pitch = Float(settings.pitchCents)
        }
    }

    func play() {
        guard !playing else { return }
        error = nil
        if time < range.lowerBound || time >= range.upperBound { time = range.lowerBound }
        firstTick = time == 0
        if let file { playFile(file) }
        else if let music { playMusic(music) }
        if !playing { recordingTurns = false }
    }

    private func playFile(_ file: AVAudioFile) {
        AudioSessionMode.activate(.playback)
        do {
            if node.engine == nil {
                engine.attach(node)
                engine.attach(pitch)
                engine.connect(node, to: pitch, format: file.processingFormat)
                engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            }
            applyPitch()
            if !engine.isRunning { try engine.start() }
            origin = time
            let sampleRate = file.processingFormat.sampleRate
            let start = AVAudioFramePosition(origin * sampleRate)
            let length = AVAudioFramePosition(range.upperBound * sampleRate) - start
            guard length > 0 else { engine.pause(); return }
            generation += 1
            let token = generation
            node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(clamping: length),
                                 at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in self?.finished(token) }
            }
            node.play()
            playing = true
        } catch { self.error = error.localizedDescription }
    }

    private func finished(_ token: Int) {
        guard generation == token, let file else { return }
        pause()
        time = range.lowerBound
        if loop != nil {
            firstTick = time == 0
            playFile(file)
        } else {
            recordingTurns = false
        }
    }

    // Only an explicit Play may replace the Music queue. A later system track
    // change or play action in a different window relinquishes this player's control.
    private func playMusic(_ item: MPMediaItem) {
        guard MPMediaLibrary.authorizationStatus() == .authorized else {
            error = CocoaError(.fileReadNoPermission).localizedDescription
            return
        }
        Self.musicOwner?.pauseAndEndRecording()
        Self.musicOwner = self
        let player = MPMusicPlayerController.systemMusicPlayer
        generation += 1
        let token = generation
        preparing = true
        playing = true
        player.setQueue(with: MPMediaItemCollection(items: [item]))
        player.prepareToPlay { @Sendable [weak self] failure in
            let message = failure?.localizedDescription
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                guard message == nil, let player = self.ownedPlayer else {
                    self.error = message
                    self.recordingTurns = false
                    self.releaseMusic()
                    return
                }
                player.currentPlaybackTime = self.time
                self.preparing = false
                self.awaitingStart = .now + .seconds(2)
                player.play()
                self.applyPitch()
            }
        }
    }

    private var ownedPlayer: MPMusicPlayerController? {
        guard Self.musicOwner === self, let music else { return nil }
        let player = MPMusicPlayerController.systemMusicPlayer
        return player.nowPlayingItem?.persistentID == music.persistentID ? player : nil
    }

    private func releaseMusic() {
        if Self.musicOwner === self { Self.musicOwner = nil }
        preparing = false
        awaitingStart = nil
        playing = false
    }

    func pause() {
        generation += 1
        guard playing else { return }
        if usesSystemPlayer {
            if !preparing { ownedPlayer?.pause() }
            releaseMusic()
        } else {
            node.stop()
            engine.pause()
            playing = false
        }
    }

    /// A transient pause during a seek must keep recording page turns.
    func pauseAndEndRecording() {
        pause()
        recordingTurns = false
    }

    func seek(_ value: Double) {
        guard value.isFinite else { return }
        time = min(duration, max(0, value))
        guard playing else { return }
        if usesSystemPlayer {
            if time < range.lowerBound || time >= range.upperBound { time = range.lowerBound }
            firstTick = time == 0
            if !preparing { ownedPlayer?.currentPlaybackTime = time }
        } else {
            pause()
            play()
        }
    }

    private func startingPage() -> Int? {
        // A recording includes its starting page at exactly zero. Emit it
        // only once even if the playback clock stays at zero for several ticks.
        if firstTick {
            firstTick = false
            if settings.replayEnabled, !recordingTurns,
               let start = settings.marks.last(where: { $0.time == 0 }) { return start.page }
        }
        return nil
    }

    func tick() -> Int? {
        guard playing, !preparing else { return nil }
        let previous = time
        if usesSystemPlayer {
            guard let player = ownedPlayer else {
                releaseMusic()
                recordingTurns = false
                return nil
            }
            // Playback can still be transitioning from paused just after play().
            if let deadline = awaitingStart {
                if player.playbackState != .playing && .now < deadline { return nil }
                awaitingStart = nil
                applyPitch()
            }
            guard player.playbackState == .playing else {
                releaseMusic()
                recordingTurns = false
                return nil
            }
            if let page = startingPage() { return page }
            let now = player.currentPlaybackTime
            guard now.isFinite, now >= 0 else { return nil }
            if now >= range.upperBound, loop != nil {
                seek(range.lowerBound)
            } else {
                time = min(duration, now)
            }
        } else {
            guard engine.isRunning else {
                pauseAndEndRecording()
                return nil
            }
            if let page = startingPage() { return page }
            guard let render = node.lastRenderTime, let position = node.playerTime(forNodeTime: render),
                  position.sampleRate > 0 else { return nil }
            time = min(range.upperBound, origin + Double(position.sampleTime) / position.sampleRate)
        }
        guard settings.replayEnabled, !recordingTurns else { return nil }
        return settings.page(after: previous, through: time)
    }
}
