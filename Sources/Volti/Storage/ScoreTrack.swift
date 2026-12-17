import Foundation

enum ScoreTrack: Codable, Hashable, Sendable {
    case file(String)      // Application Support/Audio, including recordings
    case document(String)  // shared file in Documents
    case music(UInt64)     // system media library persistent ID

    /// Only strip the generated eight hex characters and dash on private files.
    var privatePrefix: String {
        guard case .file(let name) = self, name.count > 9 else { return "" }
        let prefix = name.prefix(9)
        guard prefix.last == "-", prefix.dropLast().allSatisfy({ $0.isASCII && $0.isHexDigit })
        else { return "" }
        return String(prefix)
    }

    var displayName: String {
        switch self {
        case .file(let name): String(name.dropFirst(privatePrefix.count))
        case .document(let name): name
        case .music: "Music"
        }
    }

    var isRecording: Bool {
        guard case .file = self else { return false }
        return displayName.hasPrefix("Recording ") && displayName.lowercased().hasSuffix(".m4a")
    }

    private var valid: Bool {
        switch self {
        case .file(let name), .document(let name):
            return !name.isEmpty && name != "." && name != ".." && !name.contains("/")
                && !name.contains("\u{0}")
        case .music: return true
        }
    }

    static func encode(_ tracks: [Self]) throws -> Data? {
        guard !tracks.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(tracks)
    }

    static func decode(_ data: Data?) throws -> [Self] {
        guard let data else { return [] }
        let tracks = try JSONDecoder().decode([Self].self, from: data)
        try validate(tracks)
        return tracks
    }

    static func validate(_ tracks: [Self]) throws {
        guard tracks.allSatisfy(\.valid), Set(tracks).count == tracks.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }
}

extension Array where Element == ScoreTrack {
    func replacingTrack(_ old: ScoreTrack, with replacement: ScoreTrack?) -> Self {
        guard let replacement else { return filter { $0 != old } }
        return remappingTracks([old: replacement])
    }

    /// Apply file operations simultaneously. A destination already linked
    /// keeps its slot, even if it follows the track being renamed.
    func remappingTracks(_ renamed: [ScoreTrack: ScoreTrack], removing removed: Set<ScoreTrack> = []) -> Self {
        var retained = Set(filter { renamed[$0] == nil && !removed.contains($0) })
        return compactMap { track in
            guard !removed.contains(track) else { return nil }
            guard let replacement = renamed[track] else { return track }
            return retained.insert(replacement).inserted ? replacement : nil
        }
    }
}

extension Score {
    /// The recordings list matches the full private filename, including its generated prefix.
    var linkedPrivateAudioNames: Set<String> {
        Set(audioTracks.compactMap { track -> String? in
            guard case .file(let name) = track else { return nil }
            return name
        })
    }

    var audioTracks: [ScoreTrack] {
        get { (try? ScoreTrack.decode(audioData)) ?? [] }
        set {
            do { audioData = try ScoreTrack.encode(newValue) }
            catch { return }
        }
    }
}
