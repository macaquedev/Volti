import Foundation

struct PlaybackTimeline {
    static let precisionPointsPerSecond = 100.0
    let duration: Double

    init(duration: Double) {
        self.duration = duration.isFinite ? max(0, duration) : 0
    }

    func time(at fraction: Double) -> Double {
        min(1, max(0, fraction)) * duration
    }

    func fraction(at time: Double) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, time / duration))
    }

    func precisionTime(from start: Double, translation: Double) -> Double {
        min(duration, max(0, start - translation / Self.precisionPointsPerSecond))
    }
}

struct PlaybackSettings: Codable, Equatable {
    struct Mark: Identifiable, Codable, Equatable {
        var id = UUID()
        var time: Double
        var page: Int
    }

    static let speedPercentRange = 25...200
    static let semitoneRange = -12...12
    static let centsRange = -50...50

    private static func clamped(_ value: Int, to bounds: ClosedRange<Int>) -> Int {
        min(bounds.upperBound, max(bounds.lowerBound, value))
    }

    var speed = 1.0 {
        didSet {
            let percent = Int(exactly: (speed * 100).rounded()) ?? 100
            speed = Double(Self.clamped(percent, to: Self.speedPercentRange)) / 100
        }
    }
    var speedPercent: Int {
        get { Int((speed * 100).rounded()) }
        set { speed = Double(Self.clamped(newValue, to: Self.speedPercentRange)) / 100 }
    }
    var semitones = 0 { didSet { semitones = Self.clamped(semitones, to: Self.semitoneRange) } }
    var cents = 0 { didSet { cents = Self.clamped(cents, to: Self.centsRange) } }
    var pitchCents: Int { semitones * 100 + cents }

    var locked = false
    var loopEnabled = false
    var loopStart = 0.0
    var loopEnd: Double? = 0
    var marks: [Mark] = []
    var replayEnabled = false

    init() {}

    init(from decoder: Decoder) throws {
        // Assign through an initialized value so decoding uses the same bounds as edits.
        var result = PlaybackSettings()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        result.speed = try values.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        result.semitones = try values.decodeIfPresent(Int.self, forKey: .semitones) ?? 0
        result.cents = try values.decodeIfPresent(Int.self, forKey: .cents) ?? 0
        result.locked = try values.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        result.loopEnabled = try values.decodeIfPresent(Bool.self, forKey: .loopEnabled) ?? false
        result.loopStart = try values.decodeIfPresent(Double.self, forKey: .loopStart) ?? 0
        // Legacy tracks without an end marker played to the end of the file.
        result.loopEnd = try values.decodeIfPresent(Double.self, forKey: .loopEnd)
        result.marks = try values.decodeIfPresent([Mark].self, forKey: .marks) ?? []
        result.replayEnabled = try values.decodeIfPresent(Bool.self, forKey: .replayEnabled) ?? !result.marks.isEmpty
        self = result
    }

    func range(duration: Double) -> ClosedRange<Double> {
        loopRange(duration: duration) ?? 0...PlaybackTimeline(duration: duration).duration
    }

    func loopRange(duration: Double) -> ClosedRange<Double>? {
        let end = loopEnd ?? duration
        guard loopEnabled, duration.isFinite, duration > 0.1, loopStart.isFinite,
              end.isFinite, end > max(0, loopStart) else { return nil }
        // Keep short existing loops playable, even after replacing a track.
        let start = min(max(0, loopStart), duration - 0.1)
        return start...min(duration, max(start + 0.1, end))
    }

    // An unset loop draws both handles at zero, even though playback spans the track.
    func loopHandles(duration: Double) -> ClosedRange<Double> {
        loopRange(duration: duration) ?? 0...0
    }

    // New handle positions keep a two-second gap, capped at the track length.
    // Reconcile the other endpoint if the file has since been replaced by a shorter one.
    mutating func setLoopStart(_ time: Double, duration: Double) {
        guard duration.isFinite, duration > 0, time.isFinite else { return }
        if let loopEnd { self.loopEnd = min(loopEnd, duration) }
        loopStart = max(0, min(time, (loopEnd ?? duration) - 2))
    }

    mutating func setLoopEnd(_ time: Double, duration: Double) {
        guard duration.isFinite, duration > 0, time.isFinite else { return }
        loopStart = max(0, min(loopStart, duration - 2))
        loopEnd = min(duration, max(time, loopStart + 2))
    }

    static func clock(_ seconds: Double, precision: Bool = false) -> String {
        let ticks = Int(exactly: (seconds * (precision ? 100 : 1)).rounded()) ?? 0
        let positive = max(0, ticks)
        let whole = precision ? positive / 100 : positive
        let text = "\(whole / 60)" + String(format: ":%02d", whole % 60)
        return precision ? text + String(format: ".%02d", positive % 100) : text
    }

    static func replayTime(_ text: String, duration: Double) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let last = parts.last,
              last.allSatisfy({ $0.isNumber || $0 == "." }),
              let seconds = Double(last), seconds.isFinite else { return nil }
        var time = seconds
        if parts.count == 2 {
            guard seconds < 60, let minutes = UInt(parts[0]) else { return nil }
            time += Double(minutes) * 60
        }
        return duration.isFinite && time <= duration ? time : nil
    }

    mutating func record(page: Int, at time: Double) {
        guard time.isFinite, time >= 0 else { return }
        // A turn immediately after Begin must not erase the starting page.
        marks.removeAll { ($0.time == 0) == (time == 0) && abs($0.time - time) < 0.05 }
        marks.append(Mark(time: time, page: page))
        marks.sort { $0.time < $1.time }
    }

    // A different window may have recorded or edited this track while the card was open.
    mutating func applyReplayEdits(_ edited: [Mark], original: [Mark]) {
        guard marks == original else { return }
        marks = edited
        if marks.isEmpty { replayEnabled = false }
    }

    func page(after previous: Double, through current: Double) -> Int? {
        // Older saved marks can be out of chronological order.
        var latest: Mark?
        for mark in marks where previous < mark.time && mark.time <= current {
            if let latest, latest.time > mark.time { continue }
            latest = mark
        }
        return latest?.page
    }
}

extension PlaybackSettings {
    static func load(forKey key: String, defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(forKey key: String, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: key)
    }
}
