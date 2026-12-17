import Foundation

@main
struct MetronomeChecks {
    static func main() throws {
        checkPianoLayout()
        checkPitchPipe()
        var playback = MetronomePlayback()
        playback.select(.visible)
        playback.select(.off)
        playback.setTempo("88")
        precondition(playback.start(tempo: 0) == .visible && playback.tempoOverride == 88)
        playback.setTempo("")
        precondition(playback.tempoOverride == nil)
        precondition(playback.start(tempo: 60) == .visible && playback.tempoOverride == 60)
        playback.setTempo("nan")
        precondition(playback.tempoOverride == 60)
        playback.select(.off)
        precondition(playback.start(tempo: 0) == .visible && playback.tempoOverride == nil)
        playback.select(.both)
        precondition(playback.start(tempo: Int.max) == .both && playback.tempoOverride == 300)
        playback.select(.audible)
        precondition(playback.lastMode == .audible && playback.tempoOverride == 300)
        playback.setTempo("1")
        precondition(playback.tempoOverride == 20)
        let width = MetronomePreferences.borderWidth
        precondition(width(0) == 5 && width(1) == 7.5 && width(2) == 10)
        precondition(width(-1) == 5 && width(Int.max) == 5)

        let capacity = MetronomeSample.capacity
        precondition(capacity(48_000, Int64.max, 2) == 48_000)
        precondition(capacity(44_100, 300, 1) == 300)
        precondition(capacity(48_000, 0, 2) == nil)
        precondition(capacity(48_000, 100, 3) == nil)
        precondition(capacity(48_000, 100, 0) == nil)
        for rate in [0.0, -1, .nan, .infinity, 192_001] {
            precondition(capacity(rate, 1, 1) == nil)
        }
        let sample = MetronomeSample(frames: [-1, 0, 1], sampleRate: 24_000)
        precondition(sample.value(at: 0.5) == -0.5 && sample.value(at: 1.5) == 0.5)
        precondition(sample.value(at: 2.5) == 1 && sample.value(at: 3) == nil)
        precondition(sample.value(at: -1) == nil && sample.value(at: .nan) == nil)

        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        for name in ["a.WAV", "b.wav", "c.m4a", ".hidden.wav"] {
            try Data().write(to: directory.appendingPathComponent(name))
        }
        try fm.createDirectory(at: directory.appendingPathComponent("folder.wav"), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: directory.appendingPathComponent("link.wav"),
                                  withDestinationURL: directory.appendingPathComponent("a.WAV"))
        precondition(MetronomePreferences.files(in: directory).map(\.lastPathComponent).sorted() == ["a.WAV", "b.wav"])
        print("PASS: visual beat size, PCM bounds, interpolation and local WAV discovery")
    }
}
