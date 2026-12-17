import Foundation

@main
struct PlaybackChecks {
    static func checkRetimedMarks() throws {
        var settings = PlaybackSettings()
        settings.record(page: 2, at: 10)
        settings.record(page: 3, at: 11)
        // The editor persists changes immediately, but sorts only when dismissed.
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

    static func main() throws {
        try checkRetimedMarks()
        checkQueueRefresh()
        var beats = AutoturnCounter()
        for limit in [1, 2, 3, 32, 64] {
            for i in 1...limit {
                let expected: AutoturnCounter.Event? = i == limit ? .advance : i == (limit + 1) / 2 ? .halfway : nil
                precondition(beats.beat(limit: limit) == expected)
            }
        }
        _ = beats.beat(limit: 4)
        beats.reset()
        precondition(beats.beat(limit: 4) == nil)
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
}

struct SetlistItem {
    let id: Int64?
    let scoreID: Int64?
}

private func checkQueueRefresh() {
    let repeatScore = Score(id: 1, sha256: "a")
    let other = Score(id: 2, sha256: "b")
    let rows = [SetlistItem(id: 21, scoreID: 1), SetlistItem(id: 22, scoreID: 2),
                SetlistItem(id: 23, scoreID: 1)]
    let scores = [Int64(1): repeatScore, 2: other]
    let queue = PlaybackQueue<Score>(setlist: rows, playing: rows[2]) { scores[$0] }!
    let replacement = Score(id: 2, sha256: "different")
    let changed = [Int64(1): repeatScore, 2: replacement]
    let refreshed = queue.refreshed(playing: repeatScore, from: changed)
    precondition(refreshed?.index == 1 && refreshed?.currentSetlistItemID == 23)
    precondition(refreshed?.moved(by: -1)?.currentSetlistItemID == 21)
    precondition(queue.refreshed(playing: replacement, from: changed) == nil)
    print("PASS: repeated occurrence retained and replacement PDF excluded from score links")
}
