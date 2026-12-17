import Foundation

enum MetronomePreferences {
    static let tick = "setting.metronome.tick"
    static let tock = "setting.metronome.tock"
    static let tint = "setting.metronome.tint"
    static let size = "setting.metronome.size"

    static func borderWidth(size: Int, downbeat: Bool) -> CGFloat {
        let scale: CGFloat = switch size {
        case 1: 1.5
        case 2: 2
        default: 1
        }
        return (downbeat ? 14 : 8) * scale
    }

    // Store only a relative filename so preferences survive container moves.
    static func files(in directory: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let urls = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return (urls ?? []).filter { url in
            guard url.pathExtension.lowercased() == "wav",
                  let info = try? url.resourceValues(forKeys: keys) else { return false }
            return info.isRegularFile == true && info.isSymbolicLink != true
        }
    }
}

/// Decoded mono PCM, bounded to one second per click. Read at the engine's
/// sample rate without opening files or resampling whole buffers in render().
struct MetronomeSample: Sendable {
    let frames: [Float]
    let sampleRate: Double

    static func capacity(sampleRate: Double, length: Int64, channels: Int) -> Int? {
        guard (1...2).contains(channels), (1...192_000).contains(sampleRate), length > 0 else { return nil }
        return Int(min(Int64(sampleRate), length))
    }

    func value(at position: Double) -> Float? {
        guard position >= 0, position < Double(frames.count) else { return nil }
        let i = Int(position)
        let first = frames[i]
        let next = frames[min(i + 1, frames.count - 1)]
        return first + Float(position - Double(i)) * (next - first)
    }
}
