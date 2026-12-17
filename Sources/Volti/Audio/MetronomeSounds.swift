@preconcurrency import AVFoundation

struct MetronomeSounds: Sendable {
    var tick: MetronomeSample?
    var tock: MetronomeSample?

    static func library() -> [String: URL] {
        var files = [String: URL]()
        for url in MetronomePreferences.files(in: .documentsDirectory) {
            files[url.lastPathComponent] = url
        }
        for url in MetronomePreferences.files(in: AudioLibrary.directory) {
            files["audio/" + url.lastPathComponent] = url
        }
        return files
    }

    static func load(tick: String, tock: String) async -> Self {
        guard !tick.isEmpty || !tock.isEmpty else { return Self() }
        let files = library()
        let first = files[tick].flatMap(decode)
        return Self(tick: first, tock: tick == tock ? first : files[tock].flatMap(decode))
    }

    private static func decode(_ url: URL) -> MetronomeSample? {
        guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) else { return nil }
        let format = file.processingFormat
        guard let count = MetronomeSample.capacity(sampleRate: format.sampleRate, length: file.length,
                                                   channels: Int(format.channelCount)),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return nil }
        do { try file.read(into: buffer, frameCount: AVAudioFrameCount(count)) } catch { return nil }
        guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { return nil }
        let frames = (0..<Int(buffer.frameLength)).map { index -> Float in
            let left = channels[0][index]
            let value = format.channelCount == 2 ? (left + channels[1][index]) * 0.5 : left
            return value.isFinite ? max(-1, min(1, value)) : 0
        }
        return MetronomeSample(frames: frames, sampleRate: format.sampleRate)
    }
}
