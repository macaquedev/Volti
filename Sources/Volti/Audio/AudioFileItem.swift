import Foundation
@preconcurrency import AVFoundation

struct AudioFileItem: Identifiable, Hashable, Sendable {
    let id: ScoreTrack
    let name: String
    let artist: String?
    let album: String?
    let isRecording: Bool
    let url: URL
    let identity: DiskFile

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    nonisolated static func directory(for track: ScoreTrack) throws -> URL {
        switch track {
        case .document: .documentsDirectory
        case .file: AudioLibrary.directory
        case .music: throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    private static let extensions: Set<String> = [
        "aac", "aif", "aiff", "aifc", "caf", "flac", "m4a", "mp3", "wav"
    ]

    fileprivate static func regularFile(_ url: URL) throws -> DiskFile {
        guard url.isFileURL, extensions.contains(url.pathExtension.lowercased()) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let file = try DiskFile(url: url)
        guard file.size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    nonisolated static func validate(_ url: URL) throws {
        _ = try regularFile(url)
        try validateLength(url)
    }

    fileprivate static func validateLength(_ url: URL) throws {
        guard try AVAudioFile(forReading: url).length > 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    nonisolated static func library() async throws -> [Self] {
        var items = [Self]()
        for directory in [URL.documentsDirectory, AudioLibrary.directory] {
            let documents = directory == URL.documentsDirectory
            let urls: [URL]
            do {
                guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw CocoaError(.fileReadUnknown)
                }
                urls = try FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            } catch CocoaError.fileReadNoSuchFile where !documents {
                // The private Audio directory is created on the first import or recording.
                continue
            }
            for url in urls where extensions.contains(url.pathExtension.lowercased()) {
                try Task.checkCancellation()
                let track = documents ? ScoreTrack.document(url.lastPathComponent) : .file(url.lastPathComponent)
                if let item = await track.metadata() { items.append(item) }
            }
        }
        try Task.checkCancellation()
        return items
    }
}

extension ScoreTrack {
    private func localFile() throws -> DiskFile {
        try Self.validate([self])
        let root = try AudioFileItem.directory(for: self)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CocoaError(.fileReadUnknown)
        }
        switch self {
        case .document(let name), .file(let name):
            return try AudioFileItem.regularFile(root.appendingPathComponent(name))
        case .music: throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    nonisolated func localURL() throws -> URL { try localFile().url }

    nonisolated func metadata() async -> AudioFileItem? {
        guard !Task.isCancelled, let file = try? localFile(),
              let tags = await AudioTags.shared.read(file), !Task.isCancelled,
              (try? DiskFile(url: file.url)) == file else { return nil }
        return AudioFileItem(id: self, name: displayName, artist: tags.artist, album: tags.album,
                             isRecording: isRecording, url: file.url, identity: file)
    }

    nonisolated func artwork() async -> Data? {
        guard !Task.isCancelled, let file = try? localFile(),
              let item = await AudioTags.shared.read(file)?.artwork, !Task.isCancelled else { return nil }
        let data = try? await item.load(.dataValue)
        guard !Task.isCancelled, (try? DiskFile(url: file.url)) == file else { return nil }
        return data
    }
}

/// Share one metadata load between the picker, linked rows and the player.
/// Keep only a small working set and defer artwork bytes until requested.
private actor AudioTags {
    static let shared = AudioTags()

    struct Fields: Sendable {
        let artist: String?
        let album: String?
        let artwork: AVMetadataItem?
    }

    private var entries = [URL: (file: DiskFile, task: Task<Fields?, Never>)]()

    func read(_ file: DiskFile) async -> Fields? {
        if let entry = entries[file.url], entry.file == file { return await entry.task.value }
        let task = Task<Fields?, Never> {
            guard (try? AudioFileItem.validateLength(file.url)) != nil else { return nil }
            let asset = AVURLAsset(url: file.url)
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            func item(_ key: AVMetadataIdentifier) -> AVMetadataItem? {
                AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: key).first
            }
            return Fields(artist: try? await item(.commonIdentifierArtist)?.load(.stringValue),
                          album: try? await item(.commonIdentifierAlbumName)?.load(.stringValue),
                          artwork: item(.commonIdentifierArtwork))
        }
        if entries.count >= 32, let key = entries.keys.first { entries[key] = nil }
        entries[file.url] = (file, task)
        let result = await task.value
        if result == nil, entries[file.url]?.file == file { entries[file.url] = nil }
        return result
    }
}
