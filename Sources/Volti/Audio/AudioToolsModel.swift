@preconcurrency import AVFoundation
import Foundation
import Observation

enum MetronomeMode: String, CaseIterable, Identifiable {
    case off, audible, visible, both

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var isAudible: Bool { self == .audible || self == .both }
    var isVisible: Bool { self == .visible || self == .both }
}

enum PitchName {
    static let sharps = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let transpositions = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    static func frequency(midi: Double, a4: Double) -> Double { a4 * pow(2, (midi - 69) / 12) }
}

struct TunerReading: Equatable {
    var noteIndex: Int
    var octave: Int
    var cents: Double
    var frequency: Double

    var letter: String { String(PitchName.sharps[noteIndex].prefix(1)) }
    var accidental: String { PitchName.sharps[noteIndex].count > 1 ? "#" : "" }
}

@MainActor
@Observable
final class AudioToolsModel {
    private let defaults = UserDefaults.standard

    var utility: AudioUtility {
        didSet { defaults.set(utility.rawValue, forKey: AudioUtility.storageKey) }
    }

    // MARK: Metronome state

    @ObservationIgnored var saveTempo: (Int64, Int) -> Void = { _, _ in }
    @ObservationIgnored private var scoreID: Int64?
    private var meterKey: String { scoreID.map { "metronome.meter.\($0)" } ?? "metronome.beatsPerMeasure" }
    var channel = ClickChannel.both { didSet { syncClick() } }
    var tempo: Double { didSet { tempoDidChange() } }
    var beatsPerMeasure: Int { didSet { if !applyingScoreTempo { defaults.set(beatsPerMeasure, forKey: meterKey) }; syncClick() } }
    var mode: MetronomeMode = .off { didSet { modeDidChange() } }
    private var beatKey = "metronome.autoturnBeats"
    var autoturnBeats: Int {
        didSet {
            if !applyingScoreTempo { defaults.set(autoturnBeats, forKey: beatKey) }
            counter.reset()
        }
    }
    var autoturnEnabled = false { didSet { counter.reset() } }
    var countInMeasures: Int { didSet { defaults.set(countInMeasures, forKey: "metronome.countInMeasures") } }
    private(set) var isCountingIn = false
    private(set) var beatPulse = 0
    private(set) var lastBeatWasDownbeat = false
    var knobAngle: Double = -52

    @ObservationIgnored var onAutoturn: (AutoturnCounter.Event) -> Void = { _ in }
    @ObservationIgnored private var click: ClickSynth?
    @ObservationIgnored private var clickEngine: SourceEngine?
    @ObservationIgnored private var counter = AutoturnCounter()
    @ObservationIgnored private var countInBeatsLeft = 0
    @ObservationIgnored private var tapTimes: [Date] = []

    // MARK: Pitch state

    var pitchNote: Int { didSet { defaults.set(pitchNote, forKey: "pitch.note"); syncTone() } }
    var pitchOctave: Int { didSet { defaults.set(pitchOctave, forKey: "pitch.octave"); syncTone() } }
    var timbre: ToneTimbre { didSet { defaults.set(timbre.rawValue, forKey: "pitch.timbre"); syncTone() } }
    var repeatsTone: Bool { didSet { defaults.set(repeatsTone, forKey: "pitch.repeats"); syncTone() } }
    var referenceA4: Double { didSet { defaults.set(referenceA4, forKey: "audio.referenceA4"); syncTone() } }
    private(set) var isPlayingTone = false
    @ObservationIgnored private var tone: ToneSynth?
    @ObservationIgnored private var toneEngine: SourceEngine?

    // MARK: Tuner state

    var transposition: Int { didSet { defaults.set(transposition, forKey: "tuner.transposition") } }
    private(set) var reading: TunerReading?
    private(set) var isListening = false
    private(set) var tunerMessage: String?
    @ObservationIgnored private var listener: PitchListener?
    @ObservationIgnored private var smoothedMidi: Double?
    @ObservationIgnored private var applyingScoreTempo = false

    init() {
        let defaults = UserDefaults.standard
        func number<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        utility = defaults.string(forKey: AudioUtility.storageKey).flatMap(AudioUtility.init) ?? .metronome
        tempo = number("metronome.tempo", 92.0)
        beatsPerMeasure = number("metronome.beatsPerMeasure", 4)
        autoturnBeats = number("metronome.autoturnBeats", 0)
        countInMeasures = number("metronome.countInMeasures", 0)
        pitchNote = number("pitch.note", 0)
        pitchOctave = number("pitch.octave", 3)
        timbre = defaults.string(forKey: "pitch.timbre").flatMap(ToneTimbre.init) ?? .clarinet
        repeatsTone = number("pitch.repeats", false)
        referenceA4 = number("audio.referenceA4", 440.0)
        transposition = number("tuner.transposition", 0)
    }

    // MARK: Metronome

    static let tempoRange = 20.0...300.0

    func nudgeTempo(by delta: Double) {
        tempo = min(Self.tempoRange.upperBound, max(Self.tempoRange.lowerBound, (tempo + delta).rounded()))
    }

    func tap() {
        let now = Date()
        if let last = tapTimes.last, now.timeIntervalSince(last) > 2 { tapTimes.removeAll() }
        tapTimes.append(now)
        tapTimes = Array(tapTimes.suffix(5))
        beatPulse += 1
        lastBeatWasDownbeat = tapTimes.count == 1
        guard tapTimes.count >= 2, let first = tapTimes.first, let last = tapTimes.last else { return }
        let interval = last.timeIntervalSince(first) / Double(tapTimes.count - 1)
        guard interval > 0 else { return }
        tempo = min(Self.tempoRange.upperBound, max(Self.tempoRange.lowerBound, (60 / interval).rounded()))
    }

    func startCountIn() {
        if isCountingIn {
            mode = .off
            return
        }
        countInBeatsLeft = max(1, countInMeasures) * max(1, beatsPerMeasure)
        isCountingIn = true
        startClick(restart: true)
    }

    private func tempoDidChange() {
        if !applyingScoreTempo {
            if let scoreID { saveTempo(scoreID, Int(tempo.rounded())) }
            else { defaults.set(tempo, forKey: "metronome.tempo") }
        }
        syncClick()
    }

    func useScore(_ score: Score?) {
        applyingScoreTempo = true
        defer { applyingScoreTempo = false }
        scoreID = score?.id
        beatsPerMeasure = defaults.object(forKey: meterKey) as? Int ?? 4
        let target = score?.tempo.map(Double.init) ?? (defaults.object(forKey: "metronome.tempo") as? Double ?? 92)
        tempo = min(Self.tempoRange.upperBound, max(Self.tempoRange.lowerBound, target))
    }

    private func modeDidChange() {
        counter.reset()
        isCountingIn = false
        if mode == .off {
            stopClick()
        } else {
            startClick(restart: clickEngine?.isRunning != true)
        }
    }

    private var clickSettings: ClickSettings {
        ClickSettings(tempo: tempo, beatsPerMeasure: beatsPerMeasure, audible: isCountingIn || mode.isAudible, channel: channel)
    }

    private func syncClick() { click?.update(clickSettings) }

    private func startClick(restart: Bool) {
        AudioSessionMode.activate(isListening ? .recording : .playback)
        if clickEngine == nil {
            let sampleRate = SourceEngine.currentSampleRate
            let synth = ClickSynth(sampleRate: sampleRate) { [weak self] beat in
                DispatchQueue.main.async { self?.handleBeat(beat) }
            }
            click = synth
            clickEngine = SourceEngine(sampleRate: sampleRate, channels: 2) { frames, buffers in synth.render(frames: frames, into: buffers) }
        }
        syncClick()
        if restart { click?.restart() }
        clickEngine?.start()
    }

    private func stopClick() {
        clickEngine?.stop()
        click?.restart()
    }

    private func handleBeat(_ beatInMeasure: Int) {
        beatPulse += 1
        lastBeatWasDownbeat = beatInMeasure == 0
        if isCountingIn {
            countInBeatsLeft -= 1
            if countInBeatsLeft <= 0 {
                mode = .off
            }
            return
        }
        guard autoturnEnabled, autoturnBeats > 0, mode != .off else { return }
        if let event = counter.beat(limit: autoturnBeats) { onAutoturn(event) }
    }

    func usePage(scoreID: Int64?, page: Int) {
        beatKey = scoreID.map { "metronome.autoturn.\($0).\(page)" } ?? "metronome.autoturnBeats"
        applyingScoreTempo = true
        defer { applyingScoreTempo = false }
        autoturnBeats = defaults.object(forKey: beatKey) as? Int ?? defaults.integer(forKey: "metronome.autoturnBeats")
    }

    var showsVisualBeat: Bool { mode.isVisible && clickEngine?.isRunning == true }

    // MARK: Pitch

    var pitchFrequency: Double {
        PitchName.frequency(midi: Double(12 * (pitchOctave + 1) + pitchNote), a4: referenceA4)
    }

    func togglePitch() {
        isPlayingTone.toggle()
        if isPlayingTone {
            AudioSessionMode.activate(isListening ? .recording : .playback)
            if toneEngine == nil {
                let sampleRate = SourceEngine.currentSampleRate
                let synth = ToneSynth(sampleRate: sampleRate)
                tone = synth
                toneEngine = SourceEngine(sampleRate: sampleRate) { frames, buffers in synth.render(frames: frames, into: buffers) }
            }
            syncTone()
            toneEngine?.start()
        } else {
            syncTone()
            let engine = toneEngine
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                if !self.isPlayingTone { engine?.stop() }
            }
        }
    }

    func stopPitch() { if isPlayingTone { togglePitch() } }

    private func syncTone() {
        tone?.set(frequency: pitchFrequency, timbre: timbre, playing: isPlayingTone, repeats: repeatsTone)
    }

    // MARK: Tuner

    func startListening() {
        guard !isListening else { return }
        Task { [weak self] in
            guard let self else { return }
            guard await AVAudioApplication.requestRecordPermission() else {
                tunerMessage = "Allow microphone access in Settings to use the tuner."
                return
            }
            AudioSessionMode.activate(.recording)
            let listener = PitchListener()
            do {
                try listener.start { [weak self] frequency, _ in
                    DispatchQueue.main.async { self?.receive(frequency) }
                }
                self.listener = listener
                isListening = true
                tunerMessage = nil
            } catch {
                tunerMessage = error.localizedDescription
            }
        }
    }

    func stopListening() {
        guard isListening else { return }
        listener?.stop()
        listener = nil
        isListening = false
        smoothedMidi = nil
        AudioSessionMode.activate(.playback)
    }

    var availableInputs: [AVAudioSessionPortDescription] { AVAudioSession.sharedInstance().availableInputs ?? [] }

    var preferredInputID: String? { AVAudioSession.sharedInstance().preferredInput?.uid }

    func selectInput(_ port: AVAudioSessionPortDescription?) {
        try? AVAudioSession.sharedInstance().setPreferredInput(port)
        if isListening {
            stopListening()
            startListening()
        }
    }

    private func receive(_ frequency: Double?) {
        guard let frequency else { return }
        let midi = 69 + 12 * log2(frequency / referenceA4)
        let smoothed: Double
        if let previous = smoothedMidi, abs(previous - midi) < 0.5 {
            smoothed = previous * 0.6 + midi * 0.4
        } else {
            smoothed = midi
        }
        smoothedMidi = smoothed
        let nearest = smoothed.rounded()
        let offset = transposition <= 6 ? transposition : transposition - 12
        let written = Int(nearest) - offset
        let noteIndex = ((written % 12) + 12) % 12
        reading = TunerReading(
            noteIndex: noteIndex, octave: Int(floor(Double(written) / 12)) - 1,
            cents: (smoothed - nearest) * 100, frequency: frequency)
    }
}
