import Foundation

@main
struct PlaybackChecks {
    static func main() throws {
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
