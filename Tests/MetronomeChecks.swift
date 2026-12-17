import Foundation

@main
struct MetronomeChecks {
    static func main() throws {
        let width = MetronomePreferences.borderWidth
        precondition(width(0, true) == 14 && width(0, false) == 8)
        precondition(width(1, true) == 21 && width(1, false) == 12)
        precondition(width(2, true) == 28 && width(2, false) == 16)
        precondition(width(-1, true) == 14 && width(Int.max, false) == 8)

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
