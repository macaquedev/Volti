@preconcurrency import AVFoundation
import Observation

@MainActor
@Observable
final class LinkedTrack {
    private let file: AVAudioFile
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private let key: String
    private var origin = 0.0
    private var generation = 0
    private(set) var time = 0.0
    private(set) var playing = false
    var recordingTurns = false
    var error: String?
    var settings: PlaybackSettings {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: key)
            applyPitch()
            if oldValue.range(duration: duration) != range { seek(time) }
        }
    }

    var duration: Double { Double(file.length) / file.processingFormat.sampleRate }
    var range: ClosedRange<Double> { settings.range(duration: duration) }

    init(scoreID: Int64, name: String) throws {
        key = "linkedTrack.\(scoreID).\(name)"
        file = try AVAudioFile(forReading: AudioLibrary.url(for: name))
        guard file.length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        settings = UserDefaults.standard.data(forKey: key).flatMap {
            try? JSONDecoder().decode(PlaybackSettings.self, from: $0)
        } ?? PlaybackSettings()
        engine.attach(node)
        engine.attach(pitch)
        engine.connect(node, to: pitch, format: file.processingFormat)
        engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
        applyPitch()
        time = range.lowerBound
    }

    private func applyPitch() {
        pitch.rate = Float(settings.speed)
        pitch.pitch = Float(settings.semitones * 100)
    }

    func play() {
        guard !playing else { return }
        AudioSessionMode.activate(.playback)
        do {
            if !engine.isRunning { try engine.start() }
            if time >= range.upperBound { time = range.lowerBound }
            origin = time
            let sampleRate = file.processingFormat.sampleRate
            let start = AVAudioFramePosition(origin * sampleRate)
            let length = AVAudioFramePosition(range.upperBound * sampleRate) - start
            guard length > 0 else { return }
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
        guard generation == token else { return }
        pause()
        time = range.lowerBound
        if settings.loopEnabled { play() } else { recordingTurns = false }
    }

    func pause() {
        generation += 1
        node.stop()
        engine.pause()
        playing = false
    }

    func seek(_ value: Double) {
        let resume = playing
        if resume { pause() }
        time = min(range.upperBound, max(range.lowerBound, value))
        if resume { play() }
    }

    func tick() -> Int? {
        guard playing else { return nil }
        guard engine.isRunning else { pause(); return nil }
        guard let render = node.lastRenderTime, let position = node.playerTime(forNodeTime: render),
              position.sampleRate > 0 else { return nil }
        let previous = time
        time = min(range.upperBound, origin + Double(position.sampleTime) / position.sampleRate)
        guard !recordingTurns else { return nil }
        return settings.page(after: previous, through: time)
    }
}
