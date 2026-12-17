import Foundation

enum SettingsKeys { static let ignoreArticles = "ignoreArticles" }
struct Score {
    var title: String
    var stored: Data?
    var onRead: () -> Void = {}
    var audioData: Data? {
        get { onRead(); return stored }
        set { stored = newValue }
    }
}

struct AudioFileItem: Identifiable, Hashable, Sendable {
    let id: ScoreTrack
    let name: String
    let artist: String?
    let album: String?
    let isRecording: Bool

    init(_ name: String, artist: String? = nil, album: String? = nil, recording: Bool = false) {
        self.name = name
        id = recording ? .file(name) : .document(name)
        self.artist = artist
        self.album = album
        isRecording = recording
    }
}

// Stand-ins for the metadata cover lookup. No Music library or authorization.
struct UIImage { let size: CGSize }
struct StubArtwork {
    func image(at size: CGSize) -> UIImage? { UIImage(size: size) }
}

@MainActor
final class MPMediaItem {
    var titleReads = 0
    var title: String? {
        titleReads += 1
        return "Etude"
    }
    var artwork: StubArtwork? = StubArtwork()
}

@main
enum AudioFilesPickerChecks {
    @MainActor
    static func checkMusicCover() {
        let size = CGSize(width: 108, height: 108)
        let item = MPMediaItem()
        var ids: [UInt64] = []
        var title = MusicTrackTitle.unavailable
        let lookup: @MainActor (UInt64) throws -> MPMediaItem = { id in
            ids.append(id)
            guard id == 74 else { throw CocoaError(.fileReadNoPermission) }
            return item
        }
        let cover = loadMusicCover(id: 74, size: size, onTitle: { title = $0 }, lookup: lookup)
        precondition(ids == [74] && cover?.size == size && item.titleReads == 1)
        precondition(title.value(for: .music(74)) == "Etude")
        precondition(title.value(for: .music(75)) == nil && title.value(for: .file("a")) == nil)

        let missing = loadMusicCover(id: 75, size: size, onTitle: { title = $0 }, lookup: lookup)
        guard case .unavailable = title else { fatalError("Stale Music title") }
        precondition(ids == [74, 75] && missing == nil)

        let standalone = loadMusicCover(id: 74, size: size, onTitle: nil, lookup: lookup)
        precondition(standalone?.size == size && item.titleReads == 1)
        item.artwork = nil
        let bare = loadMusicCover(id: 74, size: size, onTitle: { title = $0 }, lookup: lookup)
        precondition(bare == nil && title.value(for: .music(74)) == "Etude")
        precondition(ids == [74, 75, 74, 74])
    }

    static func checkRecordingLinks() {
        var reads = 0
        var score = Score(title: "Practice", onRead: { reads += 1 })
        let name = "12345678-Recording 1.m4a"
        score.audioTracks = [.file(name), .document("Recording 2.m4a"), .music(74)]
        let linked = score.linkedPrivateAudioNames
        precondition(linked == [name])
        precondition(!linked.contains(name.uppercased()) && !linked.contains("Recording 1.m4a"))
        precondition(reads == 1)
        score.audioTracks = [.file("Recording 2.m4a")]
        precondition(score.linkedPrivateAudioNames == ["Recording 2.m4a"] && reads == 2)
        score.audioData = Data([0xFF])
        precondition(score.linkedPrivateAudioNames.isEmpty && reads == 3)
    }

    @MainActor
    static func main() throws {
        checkRecordingLinks()
        checkMusicCover()
        let first = AudioFileItem("01 Adagio.m4a", artist: "Study", album: "Duet")
        let last = AudioFileItem("02 Pulse.m4a", artist: "Study", album: "Duet")
        let other = AudioFileItem("03 Andante.mp3", artist: "Solo", album: "Duet")
        let recording = AudioFileItem("Practice.m4a", recording: true)
        let files = [recording, other, last, first]
        let root = AudioFileFolder()
        precondition(root.initialCategory == .files)
        precondition(first.artistAndAlbum == "Study - Duet")
        precondition(first.coverLabel?.album == "Duet" && first.coverLabel?.artist == "Study")
        precondition(recording.coverLabel == nil && recording.artistAndAlbum.isEmpty)
        precondition(AudioFileItem("No artist.wav", artist: "", album: "Duet").coverLabel == nil)
        precondition(AudioFileItem("No album.wav", artist: "Study").coverLabel == nil)
        precondition(AudioFileItem("A.wav", artist: "Solo").artistAndAlbum == "Solo")
        precondition(AudioFileItem("B.wav", artist: "", album: "Duet").artistAndAlbum == "Duet")
        let tagged = root.rows(in: files, category: .files, query: "study - duet")
        precondition(tagged.map(\.detail) == [first.artistAndAlbum, last.artistAndAlbum])
        let artists = root.rows(in: files, category: .artists, query: "")
        precondition(artists.map(\.title) == ["Solo", "Study"])
        precondition(artists.last?.detail == "1 album")
        guard case .folder(let artist) = artists[1].id else { fatalError() }
        precondition(artist.initialCategory == .albums)
        let groups = artist.rows(in: files, category: artist.initialCategory, query: "")
        precondition(groups.count == 1 && groups[0].detail == "2 tracks")
        guard case .folder(let album) = groups[0].id else { fatalError() }
        precondition(album.categories.isEmpty && album.initialCategory == .files)
        precondition(album.rows(in: files, category: .files, query: "pulse").compactMap(\.file) == [last])
        precondition(album.rows(in: files, category: .files, query: "").count == 2)
        precondition(root.rows(in: files, category: .albums, query: "due").first?.detail == "3 tracks")
        precondition(root.rows(in: files, category: .recordings, query: "").compactMap(\.file) == [recording])

        let previous: [ScoreTrack] = [.music(74), recording.id, .document("missing.mp3")]
        // The picker orders unsorted library results and retains equal-name source order.
        let two = AudioFileItem("Take 2.m4a")
        let same = AudioFileItem("Take 2.m4a", recording: true)
        let three = AudioFileItem(" Take 3.m4a")
        let ten = AudioFileItem("Take 10.m4a")
        var ordered = AudioFileSelection(previous)
        ordered.load([ten, two, three, same])
        precondition(ordered.files == [two, same, three, ten])
        for item in [ten, same, three, two] { ordered.toggle(item.id, editing: false) }
        precondition(ordered.result == previous + [two.id, same.id, three.id, ten.id])

        var selection = AudioFileSelection(previous)
        selection.load(files)
        selection.toggle(recording.id, editing: false)
        precondition(selection.result == previous)
        selection.toggle(last.id, editing: false)
        selection.toggle(first.id, editing: false)
        selection.toggle(first.id, editing: false)
        precondition(selection.result == previous + [last.id])
        selection.toggle(first.id, editing: false)
        selection.toggle(first.id, editing: true)
        selection.toggle(recording.id, editing: true)
        precondition(selection.result == previous + [first.id, last.id])
        let renamed = AudioFileItem("90 Adagio.m4a")
        selection.replace(first, with: renamed)
        precondition(selection.result == previous + [last.id, renamed.id])
        precondition(selection.marked == [renamed.id, recording.id])
        let renamedRecording = AudioFileItem("Renamed.m4a", recording: true)
        selection.replace(recording, with: renamedRecording)
        precondition(selection.linked == [.music(74), renamedRecording.id, .document("missing.mp3")])
        selection.remove([renamed.id, renamedRecording.id])
        precondition(selection.marked.isEmpty && selection.picked == [last.id])
        precondition(selection.files == [last, other])
        let restored = AudioFileItem("missing.mp3")
        selection.replace(last, with: restored)
        precondition(selection.result == [.music(74), restored.id])
        try ScoreTrack.validate(selection.result)
        var existing = AudioFileSelection([first.id, recording.id, renamed.id])
        existing.load([first, recording])
        existing.replace(first, with: renamed)
        precondition(existing.result == [recording.id, renamed.id])
        // A listed destination can disappear in another window before a rename.
        // Selections belong to the original file, never to a reused filename.
        let stale = AudioFileItem("Old name.m4a", artist: "Original")
        let updated = AudioFileItem("Old name.m4a", artist: "Replacement")
        var collision = AudioFileSelection([])
        collision.load([first, stale])
        collision.toggle(stale.id, editing: false)
        collision.toggle(stale.id, editing: true)
        collision.replace(first, with: updated)
        precondition(collision.files == [updated])
        precondition(collision.result.isEmpty && collision.marked.isEmpty)
        collision.load([first, stale])
        collision.toggle(first.id, editing: false)
        collision.toggle(first.id, editing: true)
        collision.replace(first, with: updated)
        precondition(collision.files == [updated])
        precondition(collision.result == [updated.id] && collision.marked == [updated.id])
        try ScoreTrack.validate(collision.result)

        print("Audio picker navigation, search, link ordering, file edit and missing-link checks passed")
    }
}
