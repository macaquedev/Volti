import Foundation

struct PlaybackSettings: Codable, Equatable {
    struct Mark: Identifiable, Codable, Equatable {
        var id = UUID()
        var time: Double
        var page: Int
    }

    var speed = 1.0
    var semitones = 0
    var locked = false
    var loopEnabled = false
    var loopStart = 0.0
    var loopEnd: Double?
    var marks: [Mark] = []

    func range(duration: Double) -> ClosedRange<Double> {
        guard loopEnabled, duration > 0.1 else { return 0...max(0, duration) }
        let start = min(max(0, loopStart), duration - 0.1)
        return start...min(duration, max(start + 0.1, loopEnd ?? duration))
    }

    mutating func record(page: Int, at time: Double) {
        marks.removeAll { abs($0.time - time) < 0.05 }
        marks.append(Mark(time: time, page: page))
        marks.sort { $0.time < $1.time }
    }

    func page(after previous: Double, through current: Double) -> Int? {
        marks.last { previous < $0.time && $0.time <= current }?.page
    }
}
