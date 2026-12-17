import Foundation
import GRDB

private extension ScoreTrack {
    func aliases(_ other: ScoreTrack) -> Bool {
        switch (self, other) {
        case let (.file(a), .file(b)), let (.document(a), .document(b)):
            return a.caseInsensitiveCompare(b) == .orderedSame
        default: return false
        }
    }
}

private extension AudioFileItem {
    /// Resolve the selected track again, never an arbitrary URL supplied by a caller.
    func checkedDirectory() throws -> URL {
        try ScoreTrack.validate([id])
        let filename: String
        switch id {
        case .file(let name), .document(let name): filename = name
        case .music: throw CocoaError(.fileWriteNoPermission)
        }
        let directory = try Self.directory(for: id)
        var info = stat()
        guard directory.isFileURL, lstat(directory.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              !filename.hasPrefix("."), !filename.contains("\\"),
              url == directory.appendingPathComponent(filename, isDirectory: false),
              try DiskFile(url: url) == identity else { throw CocoaError(.fileReadUnknown) }
        return directory
    }

    func checkAudio() throws {
        _ = try checkedDirectory()
        try Self.validate(url)
    }

    func replacement(title: String) throws -> (ScoreTrack, URL, String) {
        let directory = try checkedDirectory()
        let stem = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, !stem.hasPrefix("."), !stem.contains("/"), !stem.contains("\\"),
              stem.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let display = stem + "." + url.pathExtension
        let track: ScoreTrack
        let name: String
        switch id {
        case .document:
            name = display
            track = .document(name)
        case .file:
            name = id.privatePrefix + display
            track = .file(name)
        case .music: throw CocoaError(.fileWriteNoPermission)
        }
        return (track, directory.appendingPathComponent(name, isDirectory: false), display)
    }

    func movedFile(at target: URL) throws -> DiskFile {
        // A move changes ctime, but must retain the exact inode and payload.
        let file = try DiskFile(url: target)
        guard file.identity == identity.identity, file.size == identity.size, file.modified == identity.modified
        else { throw CocoaError(.fileReadUnknown) }
        return file
    }
}

extension ScoreStore {
    nonisolated func renameAudioFile(_ item: AudioFileItem, to title: String) async throws -> AudioFileItem {
        try item.checkAudio()
        return try await scanner.movingFiles(in: self) { db, move in
            let (track, destination, display) = try item.replacement(title: title)
            if track == item.id { return item }
            let file = try ScoreTrack.replace(item.id, with: track, in: db) { references in
                // A missing file can still be linked to another score. Do not
                // silently substitute this recording for the missing one.
                guard !references.contains(where: { $0 != item.id && ($0.aliases(track) || $0.aliases(item.id)) }) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                let directory = destination.deletingLastPathComponent()
                let target = destination.lastPathComponent
                let existing = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                guard !existing.contains(where: {
                    $0 != item.url.lastPathComponent && $0.caseInsensitiveCompare(target) == .orderedSame
                }) else { throw CocoaError(.fileWriteFileExists) }

                // A library-wide reference lookup can take long enough for a
                // Files edit. Recheck the same selection immediately before moving.
                _ = try item.checkedDirectory()
                var source = item.url
                if source.lastPathComponent.caseInsensitiveCompare(target) == .orderedSame {
                    // Free the original spelling on case-insensitive volumes.
                    source = directory.appendingPathComponent(".audio-\(UUID().uuidString)")
                    try move(item.url, source)
                }
                try move(source, destination)
                return try item.movedFile(at: destination)
            }
            return AudioFileItem(id: track, name: display, artist: item.artist, album: item.album,
                                 isRecording: item.isRecording, url: destination, identity: file)
        }
    }

    nonisolated func deleteAudioFiles(_ items: [AudioFileItem]) async throws {
        guard !items.isEmpty else { return }
        guard Set(items.map(\.id)).count == items.count else { throw CocoaError(.fileReadUnknown) }
        for item in items {
            try Task.checkCancellation()
            try item.checkAudio()
        }
        let staged = try await scanner.movingFiles(in: self) { db, move in
            let references = try ScoreTrack.references(in: db)
            guard !items.contains(where: { item in references.contains(where: { $0.aliases(item.id) }) }) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "Remove audio links from all scores before deleting these files."
                ])
            }
            return try items.map { item in
                let directory = try item.checkedDirectory()
                let temporary = directory.appendingPathComponent(".audio-\(UUID().uuidString)")
                try move(item.url, temporary)
                return try item.movedFile(at: temporary)
            }
        }
        // A failed commit reverses every move. Only unlink the specific
        // originals after the new library contents are committed.
        for file in staged where (try? DiskFile(url: file.url)) == file {
            if unlinkat(AT_FDCWD, file.url.path, 0) != 0 { DebugLog.write("Could not clean up staged audio file.") }
        }
    }
}
