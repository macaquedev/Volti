import Foundation

@main
struct PlaybackChecks {
    static func checkRetimedMarks() throws {
        var settings = PlaybackSettings()
        settings.record(page: 2, at: 10)
        settings.record(page: 3, at: 11)
        // Older saved marks can be out of chronological order.
        settings.marks[0].time = 12
        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(PlaybackSettings.self, from: data)
        for playback in [settings, restored] {
            precondition(playback.page(after: 9, through: 12) == 2)
            precondition(playback.page(after: 9, through: 11) == 3)
            precondition(playback.page(after: 12, through: 13) == nil)
        }
        settings.marks[0].time = 11
        precondition(settings.page(after: 9, through: 11) == 3)
    }

    private static func checkSettings() throws {
        var settings = PlaybackSettings()
        precondition(settings.speedPercent == 100 && settings.pitchCents == 0 && !settings.replayEnabled)
        for percent in 25...200 {
            settings.speedPercent = percent
            precondition(settings.speed == Double(percent) / 100 && settings.speedPercent == percent)
        }
        for speed in [0.5, 0.75, 1.0] {
            settings.speed = speed
            precondition(settings.speedPercent == Int(speed * 100))
        }
        settings.speed = .nan
        precondition(settings.speed == 1)
        for value in [Int.min, Int.max] {
            settings.speedPercent = value
            settings.semitones = value
            settings.cents = value
            precondition(settings.speedPercent == (value > 0 ? 200 : 25))
            precondition(settings.pitchCents == (value > 0 ? 1250 : -1250))
        }
        let json = """
        {"speed":0.75,"semitones":-3,"locked":true,"loopEnabled":true,"loopStart":7,
         "marks":[{"id":"00000000-0000-0000-0000-000000000001","time":1.5,"page":3}]}
        """
        let decoder = JSONDecoder()
        var old = try decoder.decode(PlaybackSettings.self, from: Data(json.utf8))
        precondition(old.replayEnabled && old.marks.first?.page == 3 && old.locked)
        precondition(old.speedPercent == 75 && old.pitchCents == -300 && old.cents == 0)
        precondition(old.loopRange(duration: 15) == 7...15)
        old.replayEnabled = false
        old.cents = 17
        let saved = try decoder.decode(PlaybackSettings.self, from: JSONEncoder().encode(old))
        precondition(saved == old && !saved.replayEnabled && saved.pitchCents == -283)
        let extreme = Data(#"{"speed":9,"semitones":9223372036854775807,"cents":-100}"#.utf8)
        let bounded = try decoder.decode(PlaybackSettings.self, from: extreme)
        precondition(bounded.speedPercent == 200 && bounded.pitchCents == 1150)
        print("PASS: adjustment bounds, legacy decoding, disabled replay and preserved marks")
    }

    private static func checkTimeline() {
        var settings = PlaybackSettings()
        settings.loopEnabled = true
        precondition(settings.loopRange(duration: 55) == nil && settings.range(duration: 55) == 0...55)
        precondition(settings.loopHandles(duration: 55) == 0...0)
        let timeline = PlaybackTimeline(duration: 55)
        precondition(timeline.time(at: -1) == 0 && timeline.time(at: 2) == 55)
        precondition(timeline.fraction(at: 27.5) == 0.5 && PlaybackTimeline(duration: 0).fraction(at: 1) == 0)
        let time = timeline.precisionTime(from: 11.36, translation: -88)
        precondition(abs(time - 12.24) < 0.00001)
        precondition(timeline.precisionTime(from: 1, translation: 200) == 0)
        precondition(timeline.precisionTime(from: 54, translation: -200) == 55)
        settings.setLoopEnd(38.10, duration: 55)
        settings.setLoopStart(14.27, duration: 55)
        settings.setLoopEnd(14.27, duration: 55)
        precondition(settings.loopRange(duration: 55) == 14.27...16.27)
        settings.setLoopStart(50, duration: 55)
        precondition(settings.loopStart == 14.27)
        settings.setLoopEnd(99, duration: 55)
        precondition(settings.loopEnd == 55)
        settings.loopEnd = 5
        precondition(settings.loopRange(duration: 55) == nil)
        precondition(settings.range(duration: .nan) == 0...0)
        precondition(PlaybackSettings.clock(55) == "0:55")
        precondition(PlaybackSettings.clock(61.55, precision: true) == "1:01.55")
        precondition(PlaybackSettings.clock(59.999, precision: true) == "1:00.00")
        for input in ["0:01.55", "1.55", " 1.55 "] {
            precondition(PlaybackSettings.replayTime(input, duration: 55) == 1.55)
        }
        for input in ["", "-1", "1:60", "NaN", "1:00:00", "55.01", "3e-2", ":"] {
            precondition(PlaybackSettings.replayTime(input, duration: 55) == nil)
        }
        print("PASS: unset and edited loops, precision ruler, replay times and seek bounds")
    }

    private static func checkShorterTrack() {
        var original = PlaybackSettings()
        original.loopEnabled = true
        original.loopStart = 10
        original.loopEnd = 30
        precondition(original.loopHandles(duration: 4) == 3.9...4)
        for duration in [1.5, 4, 11, 15] {
            var settings = original
            settings.setLoopEnd(3, duration: duration)
            let start = max(0, min(10, duration - 2))
            precondition(settings.loopRange(duration: duration) == start...min(duration, start + 2))
            precondition(settings.loopStart == start)
            settings = original
            settings.setLoopStart(1, duration: duration)
            precondition(settings.loopEnd == duration)
            precondition(settings.loopRange(duration: duration) == min(1, max(0, duration - 2))...duration)
        }
        print("PASS: loop endpoints remain editable after replacing a track with a shorter file")
    }

    private static func checkReplayEdits() {
        var settings = PlaybackSettings()
        settings.record(page: 0, at: 0)
        settings.record(page: 1, at: 0.01)
        settings.record(page: 1, at: 0.02)
        precondition(settings.marks.map(\.time) == [0, 0.02])
        settings.marks[1].time = 1.55
        settings.record(page: 2, at: 3.92)
        settings.record(page: 3, at: 6.28)
        settings.marks.remove(at: 2)
        precondition(settings.page(after: 0, through: 1.54) == nil)
        precondition(settings.page(after: 1.54, through: 1.55) == 1)
        precondition(settings.page(after: 1.55, through: 6.27) == nil)
        precondition(settings.page(after: 6.27, through: 6.28) == 3)
        settings.replayEnabled = true
        let original = settings.marks
        settings.record(page: 4, at: 7)
        settings.applyReplayEdits([], original: original)
        precondition(settings.replayEnabled && settings.marks.last?.page == 4)
        let newer = settings.marks
        settings.replayEnabled = false
        settings.applyReplayEdits(original, original: newer)
        precondition(!settings.replayEnabled && settings.marks == original)
        settings.replayEnabled = true
        settings.applyReplayEdits([], original: original)
        precondition(!settings.replayEnabled && settings.marks.isEmpty)
        print("PASS: retained starting page, edited replay time, deletion and stale replay drafts")
    }

    private static func checkKeys() {
        func key(_ track: ScoreTrack) -> String { LinkedTrackKey.settings(scoreID: 1, track: track) }
        precondition(key(.file("song.wav")) == "linkedTrack.1.song.wav")
        precondition(key(.document("song.wav")) == "linkedDocument.1.song.wav")
        precondition(key(.music(123)) == "linkedMusic.1.123")
        precondition(key(.music(123)) != LinkedTrackKey.settings(scoreID: 2, track: .music(123)))
        print("PASS: legacy track key and independent source and score namespaces")
    }

    private static func checkTrackLifecycle() {
        final class MemoryDefaults: UserDefaults {
            private var values: [String: Data] = [:]
            override func data(forKey key: String) -> Data? { values[key] }
            override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
            override func removeObject(forKey key: String) { values[key] = nil }
        }
        let defaults = MemoryDefaults()
        var score = Score(id: 1, sha256: "J")
        let pulse = ScoreTrack.document("Pulse.m4a")
        let adagio = ScoreTrack.document("Adagio.m4a")
        let other = ScoreTrack.file("Pulse.m4a")
        func key(_ track: ScoreTrack, scoreID: Int64 = 1) -> String {
            LinkedTrackKey.settings(scoreID: scoreID, track: track)
        }
        func load(_ track: ScoreTrack) -> PlaybackSettings {
            PlaybackSettings.load(forKey: key(track), defaults: defaults)
        }

        score.audioTracks = [pulse, adagio, other]
        var first = PlaybackSettings()
        first.speedPercent = 75
        first.semitones = -3
        first.cents = 19
        first.loopEnabled = true
        first.setLoopEnd(16.27, duration: 30)
        first.setLoopStart(14.27, duration: 30)
        first.record(page: 1, at: 1.55)
        first.replayEnabled = true
        first.save(forKey: key(score.audioTracks[0]), defaults: defaults)
        var second = PlaybackSettings()
        second.speedPercent = 130
        second.save(forKey: key(score.audioTracks[1]), defaults: defaults)
        precondition(PlaybackSettings.load(forKey: key(pulse, scoreID: 2), defaults: defaults) == PlaybackSettings())

        score.audioTracks = [other, adagio, pulse]
        precondition(score.audioTracks.map(load) == [PlaybackSettings(), second, first])
        score.audioTracks = []
        precondition(score.audioData == nil)
        score.audioTracks = [adagio, pulse]
        precondition(score.audioTracks.map(load) == [second, first])

        let renamed = ScoreTrack.document("Pulse II.m4a")
        score.audioTracks = score.audioTracks.replacingTrack(pulse, with: renamed)
        LinkedTrackKey.moveSettings(scoreID: 1, from: pulse, to: renamed, defaults: defaults)
        precondition(score.audioTracks.map(load) == [second, first] && load(pulse) == PlaybackSettings())
        defaults.set(Data([0xff]), forKey: key(adagio))
        precondition(load(adagio) == PlaybackSettings() && load(renamed) == first)
        print("PASS: per-track tuning, loop and replay across reorder, unlink, relink, rename and corrupt settings")
    }

    private static func checkSetlistResume() throws {
        let j = Score(id: 1, sha256: "fixture", title: "Private title")
        let list = Setlist(id: 42, createdAt: j.addedAt)
        let first = SetlistItem(id: 100, scoreID: 1, position: 0)
        let cue = SetlistItem(id: 101, scoreID: nil, placeholderTitle: "Private cue", position: 1)
        let last = SetlistItem(id: 102, scoreID: 1, position: 2)
        let rows = [first, cue, last]
        func saved(_ item: SetlistItem, in selected: [SetlistItem]? = nil) -> SetlistResume {
            let playback = SetlistPlayback(setlist: selected ?? rows, playing: item) { _ in j }!
            return SetlistResume(playback, list: list, libraryID: 6, itemCount: rows.count)!
        }
        func resolve(_ state: SetlistResume, in live: [SetlistItem]? = nil, current: Score? = nil) -> SetlistPlayback? {
            state.resolve(list: list, libraryID: 6, items: live ?? rows, scores: [1: current ?? j])
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = SetlistResumeFile(url: url)
        for item in rows {
            let state = saved(item)
            precondition(state.order == nil)
            file.save(state)
            let restored = file.read()!
            precondition(restored == state && resolve(restored)?.highlights(item) == true)
            let data = try Data(contentsOf: url)
            precondition(data.range(of: Data("Private".utf8)) == nil)
        }
        let earlier = Date(timeIntervalSince1970: 1000)
        try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: url.path)
        file.save(saved(last))
        _ = file.read()
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        precondition(attributes[.modificationDate] as? Date == earlier)
        let resume = resolve(saved(first))!
        precondition(resume.moved(by: 1)?.placeholderTitle == cue.placeholderTitle)
        precondition(resume.moved(by: 2)?.highlights(last) == true)
        precondition(resolve(saved(last))?.moved(by: 1) == nil)
        precondition(resolve(saved(cue))?.moved(by: 1)?.highlights(last) == true)
        precondition(resolve(saved(last), in: [first, cue]) == nil)
        precondition(resolve(saved(cue), in: [first, last]) == nil)
        // An edit can change a formerly manual queue into a custom order.
        // Up Next must survive a relaunch even if the list now starts with the duplicate.
        var movedFirst = first, movedLast = last
        movedFirst.position = last.position
        movedLast.position = first.position
        let edited = [movedLast, cue, movedFirst]
        let refreshed = resume.refreshed(from: [1: j], items: edited)!
        let updated = SetlistResume(refreshed, list: list, libraryID: 6, itemCount: edited.count)!
        file.save(updated)
        let reopened = resolve(file.read()!, in: edited)!
        precondition(reopened.highlights(first))
        precondition(reopened.moved(by: 1)?.highlights(cue) == true)
        precondition(reopened.moved(by: 2)?.highlights(last) == true)
        let filtered = saved(last, in: [last, first])
        precondition(filtered.order == [102, 100])
        precondition(resolve(filtered)?.moved(by: 1)?.highlights(first) == true)
        precondition(resolve(filtered, in: [last, cue])?.moved(by: 1) == nil)
        var replaced = j
        replaced.addedAt.addTimeInterval(1)
        precondition(resolve(filtered, current: replaced) == nil)
        precondition(filtered.resolve(list: list, libraryID: nil, items: rows, scores: [1: j]) == nil)
        let other = Setlist(id: 42, createdAt: replaced.addedAt)
        precondition(filtered.resolve(list: other, libraryID: 6, items: rows, scores: [1: j]) == nil)
        file.save(filtered)
        file.save(nil)
        precondition(file.read() == nil && !FileManager.default.fileExists(atPath: url.path))
        try Data([0, 1]).write(to: url)
        precondition(file.read() == nil)
        print("PASS: local score and placeholder resume, duplicates, filtering, invalidation and unchanged writes")
    }

    @MainActor private static func checkReadingOwner() {
        final class Window {}
        let registry = WindowSessions<Window>()
        let a = Window(), b = Window()
        registry.update(a, active: false)
        precondition(registry.readingOwner == nil)
        registry.update(a, active: true)
        registry.update(b, active: true)
        registry.update(a, active: false)
        registry.update(b, active: false)
        registry.update(a, active: false) // delayed background notification
        precondition(registry.focused == nil && registry.readingOwner === b)
        registry.remove(b)
        precondition(registry.readingOwner == nil)
        registry.update(a, active: true)
        var temporary: Window? = Window()
        registry.update(temporary!, active: true)
        temporary = nil
        precondition(registry.readingOwner === a)
        registry.update(a, active: false)
        precondition(registry.focused == nil && registry.readingOwner === a)
        registry.remove(a)
        precondition(registry.readingOwner == nil)
        print("PASS: last reader through inactivity, disconnection and deallocation")
    }

    static func main() throws {
        checkReadingOwner()
        try checkSetlistResume()
        try checkPlaybackIdentity()
        try checkSettings()
        checkTimeline()
        checkShorterTrack()
        checkReplayEdits()
        checkKeys()
        checkTrackLifecycle()
        try checkRetimedMarks()
        checkQueueRefresh()
        checkPlaceholderNavigation()
        checkIndexedSetlistOrder()
        checkRepeatedSetlistRows()
        var beats = AutoturnCounter()
        for limit in [1, 2, 3, 32, 64] {
            for i in 1...limit {
                let expected: AutoturnCounter.Event? = i == limit ? .advance : i == (limit + 1) / 2 ? .halfway : nil
                precondition(beats.beat(limit: limit) == expected)
            }
        }
        // An ordinary measure can repeat without a settings update. Only
        // an explicit reset invalidates callbacks queued by the renderer.
        let previousPage = beats.generation
        precondition(beats.beat(limit: 1) == .advance)
        precondition(beats.generation == previousPage)
        _ = beats.beat(limit: 4)
        beats.reset()
        precondition(previousPage != beats.generation)
        precondition(beats.beat(limit: 4) == nil)
        let beforeCountIn = beats.generation
        beats.reset()
        precondition(beats.generation != beforeCountIn && beats.generation != previousPage)
        var playback = PlaybackSettings()
        playback.loopStart = 10
        playback.loopEnd = 30
        precondition(playback.range(duration: 40) == 0...40)
        playback.loopEnabled = true
        precondition(playback.range(duration: 40) == 10...30)
        precondition(playback.range(duration: 20) == 10...20)
        precondition(playback.range(duration: 4) == 3.9...4)
        playback.record(page: 3, at: 23)
        playback.record(page: 1, at: 11)
        playback.record(page: 2, at: 11.01)
        precondition(playback.marks.map(\.page) == [2, 3])
        precondition(playback.page(after: 10, through: 11.01) == 2)
        precondition(playback.page(after: 11.01, through: 20) == nil)
        precondition(playback.page(after: 10, through: 25) == 3)
        playback.semitones = -12
        playback.speed = 0.25
        let restored = try JSONDecoder().decode(PlaybackSettings.self, from: JSONEncoder().encode(playback))
        precondition(restored == playback)
        print("PASS: loop boundaries, replay marks, ordering and persisted playback settings")
    }
}

// Compile alongside Reader/{PlaybackQueue,ScorePlayback}.swift without a database.
struct Score: Identifiable, Sendable {
    let id: Int64?
    let sha256: String
    var title = "J"
    var addedAt = Date(timeIntervalSince1970: 100)
    var legacyPDFLength: Int64?
    var deletedAt: Date?
    var missingFilename: String?
    var audioData: Data? = nil
}

struct SetlistItem: Sendable {
    let id: Int64?
    let scoreID: Int64?
    var placeholderTitle: String?
    var setlistID: Int64 = 42
    var position: Int = 0
}

private func checkPlaybackIdentity() throws {
    let original = Score(id: 7, sha256: "pdf")
    let row = SetlistItem(id: 11, scoreID: 7)
    let cursor = SetlistPlayback(setlist: [row], playing: row) { _ in original }!
    let queue = cursor.scoreQueue!
    let list = Setlist(id: 42, createdAt: original.addedAt)
    let resume = SetlistResume(cursor, list: list, libraryID: nil, itemCount: 1)!
    let window = ReaderWindowRequest(queue, startPage: nil)!

    // Old scenes have no generation date. Only that check is relaxed.
    func legacy(index: Int) throws -> ReaderWindowRequest {
        let scene = """
            {"id":"12345678-1234-1234-1234-123456789012","current":{"scoreID":7,"sha256":"pdf"},
             "entries":[{"scoreID":7,"sha256":"pdf","rowID":11}],"index":\(index)}
            """
        return try JSONDecoder().decode(ReaderWindowRequest.self, from: Data(scene.utf8))
    }
    let old = try legacy(index: 0)
    func check(_ candidate: Score, accepts: Bool = false, legacyAccepts: Bool = false) {
        let live: [Int64: Score] = [7: candidate]
        let expected = accepts ? candidate.title : nil
        precondition(queue.refreshed(playing: original, from: live)?.current.title == expected)
        precondition(cursor.refreshed(from: live, items: [row])?.title == expected)
        precondition(window.resolve(in: live, items: [row])?.current.title == expected)
        precondition(resume.resolve(list: list, libraryID: nil, items: [row], scores: live)?.title == expected)
        precondition((old.resolve(in: live, items: [row]) != nil) == legacyAccepts)
    }
    check(Score(id: 7, sha256: "pdf", title: "Renamed"), accepts: true, legacyAccepts: true)
    check(Score(id: 7, sha256: "pdf", addedAt: Date(timeIntervalSince1970: 101)), legacyAccepts: true)
    check(Score(id: 8, sha256: "pdf"))
    check(Score(id: 7, sha256: "changed"))
    check(Score(id: 7, sha256: "pdf", legacyPDFLength: 100))
    check(Score(id: 7, sha256: "pdf", deletedAt: original.addedAt))
    check(Score(id: 7, sha256: "pdf", missingFilename: "A.pdf"))
    for index in [-1, 1] {
        let invalid = try legacy(index: index)
        precondition(invalid.resolve(in: [7: original], items: [row]) == nil)
    }
    print("PASS: consistent live and restored playback identity, dateless scenes and occurrence bounds")
}

private func checkQueueRefresh() {
    let repeatScore = Score(id: 1, sha256: "a")
    let other = Score(id: 2, sha256: "b")
    let rows = [SetlistItem(id: 21, scoreID: 1), SetlistItem(id: 22, scoreID: 2),
                SetlistItem(id: 23, scoreID: 1)]
    let scores = [Int64(1): repeatScore, 2: other]
    let queue = PlaybackQueue<Score>(setlist: rows, playing: rows[2]) { scores[$0] }!
    let filtered = queue.refreshed(playing: repeatScore, from: scores, visibleItems: [21, 23])
    precondition(filtered?.index == 1 && filtered?.currentSetlistItemID == 23)
    precondition(filtered?.moved(by: -1)?.currentSetlistItemID == 21)
    precondition(queue.refreshed(playing: repeatScore, from: scores, visibleItems: [21, 22]) == nil)
    let replacement = Score(id: 2, sha256: "different")
    let changed = [Int64(1): repeatScore, 2: replacement]
    let refreshed = queue.refreshed(playing: repeatScore, from: changed)
    precondition(refreshed?.index == 1 && refreshed?.currentSetlistItemID == 23)
    precondition(refreshed?.moved(by: -1)?.currentSetlistItemID == 21)
    precondition(queue.refreshed(playing: replacement, from: changed) == nil)
    print("PASS: repeated occurrence retained and replacement PDF excluded from score links")
}

private func checkRepeatedSetlistRows() {
    let score = Score(id: 1, sha256: "j")
    let first = SetlistItem(id: 10, scoreID: score.id)
    let pause = SetlistItem(id: 11, scoreID: nil)
    let last = SetlistItem(id: 12, scoreID: score.id)
    func queue(_ rows: [SetlistItem], playing row: SetlistItem) -> PlaybackQueue<Score>? {
        PlaybackQueue(setlist: rows, playing: row) { $0 == score.id ? score : nil }
    }

    let library = PlaybackQueue([score], playing: score)
    for row in [first, last] {
        precondition(!library.highlights(score, setlistItemID: row.id))
    }
    // Find can leave the pause visible or hide it. Respect the supplied display order.
    for rows in [[first, pause, last], [last, first]] {
        let start = queue(rows, playing: rows[0])!
        let end = queue(rows, playing: rows.last!)!
        precondition(start.entries.count == 2 && start.index == 0 && end.index == 1)
        precondition(start.highlights(score, setlistItemID: rows[0].id) && !start.highlights(score))
        precondition(!start.highlights(score, setlistItemID: rows.last!.id))
        precondition(start.moved(by: 1)?.currentSetlistItemID == rows.last!.id)
        precondition(end.moved(by: -1)?.currentSetlistItemID == rows[0].id)
        precondition(start.moved(by: -1) == nil && end.moved(by: 1) == nil)
    }

    // A stale tap after removal must never select the surviving copy of the same score.
    let remaining = [first, pause]
    precondition(queue(remaining, playing: last) == nil && queue(remaining, playing: pause) == nil)
    let only = queue(remaining, playing: first)!
    precondition(only.entries.count == 1 && only.moved(by: 1) == nil && only.moved(by: -1) == nil)
    print("PASS: distinct setlist highlights, placeholder filtering, display order and stale duplicate taps")
}

private func checkPlaceholderNavigation() {
    let score = Score(id: 1, sha256: "same")
    let j = SetlistItem(id: 10, scoreID: 1)
    let cue = SetlistItem(id: 11, scoreID: nil, placeholderTitle: "Cue & Pause")
    let again = SetlistItem(id: 12, scoreID: 1)
    let unavailable = SetlistItem(id: 13, scoreID: 2)
    let repeatCue = SetlistItem(id: 14, scoreID: nil, placeholderTitle: cue.placeholderTitle)
    let rows = [j, cue, unavailable, again]
    func open(_ items: [SetlistItem], _ row: SetlistItem) -> SetlistPlayback? {
        SetlistPlayback(setlist: items, playing: row) { $0 == 1 ? score : nil }
    }
    let first = open(rows, j)!.scoreQueue!
    let middle = first.setlistPlayback!.moved(by: 1)!
    let last = middle.moved(by: 1)!.scoreQueue!
    precondition(first.index == 0 && last.index == 1 && last.currentSetlistItemID == again.id)
    precondition(middle.highlights(cue) && !middle.highlights(j) && !middle.highlights(repeatCue))
    precondition(middle.scoreQueue == nil && middle.title == "Cue & Pause" && middle.placeholderTitle == middle.title)
    precondition(last.setlistPlayback?.moved(by: -1)?.highlights(cue) == true)
    precondition(last.setlistPlayback?.moved(by: -2)?.scoreQueue?.currentSetlistItemID == j.id)
    precondition(last.setlistPlayback?.moved(by: 1) == nil && first.setlistPlayback?.moved(by: -1) == nil)
    let direct = open(rows, cue)!
    precondition(direct.moved(by: 1)?.highlights(again) == true && direct.moved(by: -1)?.highlights(j) == true)
    let only = open([repeatCue, unavailable, cue], cue)!
    precondition(only.moved(by: -1)?.highlights(repeatCue) == true && only.moved(by: 1) == nil)
    precondition(open([again, j], again)?.moved(by: 1)?.highlights(j) == true)
    precondition(open([j, again], cue) == nil && open(rows, unavailable) == nil && open([cue, cue], cue) == nil)
    let filtered = direct.refreshed(from: [1: score], items: [again, cue])
    precondition(filtered?.moved(by: -1) == nil && filtered?.moved(by: 1)?.highlights(again) == true)
    let link = last.refreshed(playing: score, from: [1: score])
    precondition(link?.setlistPlayback?.moved(by: -1)?.highlights(cue) == true)
    let hidden = last.refreshed(playing: score, from: [1: score], visibleItems: [10, 12])
    precondition(hidden?.setlistPlayback?.moved(by: -1)?.highlights(j) == true)
    let changed = SetlistItem(id: cue.id, scoreID: 1)
    precondition(direct.refreshed(from: [1: score], items: [j, changed, again]) == nil)
    var replacement = score
    replacement.addedAt.addTimeInterval(1)
    precondition(first.setlistPlayback?.refreshed(from: [1: replacement], items: rows) == nil)
    precondition(direct.refreshed(from: [1: replacement], items: rows)?.moved(by: 1) == nil)
    replacement = score
    replacement.legacyPDFLength = 100
    precondition(first.refreshed(playing: replacement, from: [1: replacement]) == nil)
    print("PASS: mixed and placeholder-only turns, direct selection, filtered occurrence refresh and stale generations")
}

private func checkIndexedSetlistOrder() {
    // Descending occurrence IDs, repeated PDFs and consecutive pauses. Validate
    // every score → display → score round trip, including after filtering.
    let scores: [Int64: Score] = [1: Score(id: 1, sha256: "a"), 2: Score(id: 2, sha256: "b")]
    var rows: [SetlistItem] = []
    for id in (1...4096).reversed() {
        let pause = id % 5 < 2
        rows.append(SetlistItem(id: Int64(id), scoreID: pause ? nil : Int64(id % 2 + 1),
                               placeholderTitle: pause ? "Pause" : nil))
    }
    func check(_ queue: PlaybackQueue<Score>, _ visible: [SetlistItem]) {
        var index = 0
        for (position, row) in visible.enumerated() where row.scoreID != nil {
            let cursor = queue.moved(by: index - queue.index!)!.setlistPlayback!
            precondition(cursor.highlights(row) && cursor.scoreQueue?.index == index)
            precondition(cursor.scoreQueue?.current.id == row.scoreID)
            let previous = position > 0 ? visible[position - 1].id : nil
            let next = position + 1 < visible.count ? visible[position + 1].id : nil
            precondition(cursor.moved(by: -1)?.currentSetlistItemID == previous)
            precondition(cursor.moved(by: 1)?.currentSetlistItemID == next)
            index += 1
        }
        precondition(index == queue.entries.count)
    }
    let queue = PlaybackQueue<Score>(setlist: rows, playing: rows[rows.count - 2]) { scores[$0] }!
    check(queue, rows)
    let visible = rows.filter { $0.id! % 3 != 0 }
    let refreshed = queue.refreshed(playing: queue.current, from: scores, visibleItems: Set(visible.compactMap(\.id)))!
    precondition(refreshed.currentSetlistItemID == queue.currentSetlistItemID)
    check(refreshed, visible)
    print("PASS: repeated setlist positions and adjacent pauses before and after filtering")
}

struct Setlist {
    let id: Int64?
    let createdAt: Date
    var isFolder = false
}
