@preconcurrency import AVFoundation
import os

enum AudioSessionMode {
    case playback, recording

    static func activate(_ mode: AudioSessionMode) {
        let session = AVAudioSession.sharedInstance()
        do {
            switch mode {
            case .playback:
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            case .recording:
                try session.setCategory(
                    .playAndRecord, mode: .measurement,
                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            }
            try session.setActive(true)
        } catch {
            DebugLog.write("audio session error: \(error.localizedDescription)")
        }
    }
}

enum ClickChannel: String, CaseIterable, Sendable {
    case left, both, right
}

struct ClickSettings: Sendable, Equatable {
    var tempo: Double
    var beatsPerMeasure: Int
    var audible: Bool
    var channel = ClickChannel.both
    var generation: UInt64 = 0
}

/// Renders metronome clicks sample-accurately and reports each beat to `onBeat`.
final class ClickSynth: @unchecked Sendable {
    private struct State {
        var settings = ClickSettings(tempo: 92, beatsPerMeasure: 4, audible: true)
        var samplesUntilBeat: Double = 0
        var beatIndex = 0
        var clickPhase: Double = 0
        var clickSamplesLeft = 0
        var clickFrequency: Double = 1000
        var clickLength = 1
        var sounds = MetronomeSounds()
        var custom: MetronomeSample?
        var position = 0.0
        var stride = 1.0
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let sampleRate: Double
    let onBeat: @Sendable (_ beatInMeasure: Int, _ generation: UInt64) -> Void

    init(sampleRate: Double, onBeat: @escaping @Sendable (Int, UInt64) -> Void) {
        self.sampleRate = sampleRate
        self.onBeat = onBeat
    }

    func update(_ settings: ClickSettings, restart: Bool = false) {
        lock.withLock { state in
            state.settings = settings
            if restart {
                state.samplesUntilBeat = 0
                state.beatIndex = 0
            }
            if restart || !settings.audible {
                state.custom = nil
                state.clickSamplesLeft = 0
            }
        }
    }

    func setSounds(_ sounds: MetronomeSounds) {
        lock.withLock { state in
            state.custom = nil
            state.sounds = sounds
        }
    }

    func render(frames: Int, into buffers: UnsafeMutableAudioBufferListPointer) {
        let reportedBeat: (Int, UInt64)? = lock.withLock { state in
            var beat: Int?
            let samplesPerBeat = sampleRate * 60 / max(10, state.settings.tempo)
            for frame in 0..<frames {
                if state.samplesUntilBeat <= 0 {
                    let inMeasure = state.beatIndex % max(1, state.settings.beatsPerMeasure)
                    beat = inMeasure
                    state.beatIndex += 1
                    state.samplesUntilBeat += samplesPerBeat
                    if state.settings.audible, let sound = inMeasure == 0 ? state.sounds.tick : state.sounds.tock {
                        state.custom = sound
                        state.position = 0
                        state.stride = sound.sampleRate / sampleRate
                        state.clickSamplesLeft = 0
                    } else if state.settings.audible {
                        state.custom = nil
                        state.clickFrequency = inMeasure == 0 ? 1287 : 995
                        state.clickLength = Int(sampleRate * (inMeasure == 0 ? 0.035 : 0.022))
                        state.clickSamplesLeft = state.clickLength
                        state.clickPhase = 0
                    }
                }
                state.samplesUntilBeat -= 1
                var sample: Float = 0
                if let custom = state.custom {
                    if let value = custom.value(at: state.position) {
                        sample = value
                        state.position += state.stride
                    } else {
                        state.custom = nil
                    }
                } else if state.clickSamplesLeft > 0 {
                    let progress = 1 - Double(state.clickSamplesLeft) / Double(state.clickLength)
                    let envelope = exp(-progress * 6)
                    sample = Float(sin(state.clickPhase) * envelope * 0.8)
                    state.clickPhase += 2 * .pi * state.clickFrequency / sampleRate
                    state.clickSamplesLeft -= 1
                }
                for (index, buffer) in buffers.enumerated() {
                    let channel = state.settings.channel
                    let muted = (channel == .left && index == 1) || (channel == .right && index == 0)
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = muted ? 0 : sample
                }
            }
            return beat.map { ($0, state.settings.generation) }
        }
        if let (beat, generation) = reportedBeat { onBeat(beat, generation) }
    }
}

/// A reference tone with a short attack and release so starting, stopping and retuning never click.
final class ToneSynth: @unchecked Sendable {
    private struct State {
        var frequency: Double = 261.63
        var harmonics: [Double] = [1]
        var decaySeconds: Double = 0
        var repeatSeconds: Double = 0
        var targetGain: Double = 0
        var gain: Double = 0
        var phase: Double = 0
        var age: Double = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let sampleRate: Double

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    func set(frequency: Double, voice: PitchPlayback, playing: Bool) {
        let harmonics = voice.style.harmonics
        let total = harmonics.reduce(0, +)
        lock.withLock { state in
            state.frequency = frequency
            state.harmonics = harmonics.map { $0 / total }
            state.decaySeconds = voice.style == .piano ? 0.85 : 0
            state.repeatSeconds = voice.repeats ? PitchPlayback.duration : 0
            if playing && state.targetGain == 0 { state.age = 0 }
            state.targetGain = playing ? 0.45 : 0
        }
    }

    func render(frames: Int, into buffers: UnsafeMutableAudioBufferListPointer) {
        lock.withLock { state in
            let step = 2 * Double.pi * state.frequency / sampleRate
            let attack = 1 / (sampleRate * 0.06)
            let release = 1 / (sampleRate * 0.03)
            for frame in 0..<frames {
                if state.gain < state.targetGain { state.gain = min(state.targetGain, state.gain + attack) }
                if state.gain > state.targetGain { state.gain = max(state.targetGain, state.gain - release) }
                state.age += 1 / sampleRate
                if state.repeatSeconds > 0 && state.age >= state.repeatSeconds { state.age = 0 }
                var value = 0.0
                if state.gain > 0 {
                    for (index, weight) in state.harmonics.enumerated() where weight > 0 {
                        value += sin(state.phase * Double(index + 1)) * weight
                    }
                    if state.decaySeconds > 0 { value *= exp(-state.age / state.decaySeconds) }
                }
                state.phase += step
                if state.phase > 2 * .pi * 1000 { state.phase -= 2 * .pi * 1000 }
                let sample = Float(value * state.gain)
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample
                }
            }
        }
    }
}

/// Owns one playback engine whose source node is fed by a render closure.
final class SourceEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let wantsToRun = OSAllocatedUnfairLock(initialState: false)
    private var configurationObserver: NSObjectProtocol?
    let sampleRate: Double

    deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    init(sampleRate: Double, channels: AVAudioChannelCount = 1, render: @escaping @Sendable (Int, UnsafeMutableAudioBufferListPointer) -> Void) {
        self.sampleRate = sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let node = Self.makeNode(format: format, render: render)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in self?.resumeAfterConfigurationChange() }
    }

    private func resumeAfterConfigurationChange() {
        guard wantsToRun.withLock({ $0 }), !engine.isRunning else { return }
        engine.prepare()
        try? engine.start()
    }

    static var currentSampleRate: Double {
        let rate = AVAudioSession.sharedInstance().sampleRate
        return rate > 0 ? rate : 48_000
    }

    private nonisolated static func makeNode(
        format: AVAudioFormat, render: @escaping @Sendable (Int, UnsafeMutableAudioBufferListPointer) -> Void
    ) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            render(Int(frameCount), UnsafeMutableAudioBufferListPointer(bufferList))
            return noErr
        }
    }

    var isRunning: Bool { engine.isRunning }

    func start() {
        wantsToRun.withLock { $0 = true }
        guard !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() } catch { DebugLog.write("audio engine error: \(error.localizedDescription)") }
    }

    func stop() {
        wantsToRun.withLock { $0 = false }
        engine.stop()
    }
}

/// Microphone capture that runs YIN on each tap buffer and reports a frequency (or nil for silence).
final class PitchListener: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let detector = YINDetector()

    func start(onPitch: @escaping @Sendable (Double?, Float) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenerError.noInput }
        input.removeTap(onBus: 0)
        Self.installTap(on: input, format: format, detector: detector, onPitch: onPitch)
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private nonisolated static func installTap(
        on input: AVAudioInputNode, format: AVAudioFormat, detector: YINDetector,
        onPitch: @escaping @Sendable (Double?, Float) -> Void
    ) {
        let sampleRate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
            let level = YINDetector.rms(samples)
            let frequency = level > 0.008 ? detector.frequency(of: samples, sampleRate: sampleRate) : nil
            onPitch(frequency, level)
        }
    }

    enum ListenerError: LocalizedError {
        case noInput
        var errorDescription: String? { "No audio input is available." }
    }
}

/// YIN fundamental-frequency estimator (de Cheveigné & Kawahara, 2002).
final class YINDetector: Sendable {
    private let threshold: Float = 0.12

    static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }

    func frequency(of samples: [Float], sampleRate: Double) -> Double? {
        let window = min(samples.count / 2, 2048)
        let minimumFrequency = 40.0
        let maximumFrequency = 2200.0
        let maxLag = min(window - 1, Int(sampleRate / minimumFrequency))
        let minLag = max(2, Int(sampleRate / maximumFrequency))
        guard maxLag > minLag + 2 else { return nil }

        var difference = [Float](repeating: 0, count: maxLag + 1)
        samples.withUnsafeBufferPointer { x in
            for lag in 1...maxLag {
                var sum: Float = 0
                for index in 0..<window {
                    let delta = x[index] - x[index + lag]
                    sum += delta * delta
                }
                difference[lag] = sum
            }
        }

        var normalised = [Float](repeating: 1, count: maxLag + 1)
        var running: Float = 0
        for lag in 1...maxLag {
            running += difference[lag]
            normalised[lag] = running > 0 ? difference[lag] * Float(lag) / running : 1
        }

        var chosen: Int?
        var lag = minLag
        while lag < maxLag {
            if normalised[lag] < threshold {
                while lag + 1 < maxLag && normalised[lag + 1] < normalised[lag] { lag += 1 }
                chosen = lag
                break
            }
            lag += 1
        }
        guard let tau = chosen else { return nil }

        let previous = normalised[tau - 1], current = normalised[tau], next = normalised[tau + 1]
        let denominator = previous + next - 2 * current
        let shift = denominator != 0 ? (previous - next) / (2 * denominator) : 0
        let refined = Double(tau) + Double(max(-1, min(1, shift)))
        let frequency = sampleRate / refined
        return (minimumFrequency...maximumFrequency).contains(frequency) ? frequency : nil
    }
}
