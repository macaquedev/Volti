import Foundation

/// The archive records the wheel's clockwise rotation, rather than its sounding note.
struct PitchPipeSetting: RawRepresentable, Equatable, Sendable {
    private(set) var noteIndex = 0
    private(set) var octaveShift = 0
    private(set) var isF = false

    init() {}

    init?(noteIndex: Int, octaveShift: Int, isF: Bool) {
        guard (0..<12).contains(noteIndex), (-1...1).contains(octaveShift) else { return nil }
        self.noteIndex = noteIndex
        self.octaveShift = octaveShift
        self.isF = isF
    }

    init?(rawValue: String) {
        guard rawValue.utf8.count <= 9 else { return nil }
        let fields = rawValue.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 3, let degrees = Int(fields[0].dropLast(2)),
              (0..<360).contains(degrees), let octave = Int(fields[1]), (0...2).contains(octave) else { return nil }
        isF = fields[2] == "F"
        noteIndex = (root + 12 - degrees / 30) % 12
        octaveShift = octave - 1
        guard self.rawValue == rawValue else { return nil }
    }

    private var root: Int { isF ? 5 : 0 }
    /// Middle C pipe spans C4–B4, middle F pipe spans F3–E4.
    var midiNote: Int { (isF ? 53 : 60) + (noteIndex + 12 - root) % 12 + octaveShift * 12 }

    func changingPipe() -> Self {
        var next = self
        next.isF.toggle()
        next.noteIndex = (next.root + 12 - rotation / 30) % 12
        return next
    }

    func selectingOctave(_ shift: Int) -> Self {
        var next = self
        next.octaveShift = max(-1, min(1, shift))
        return next
    }

    func stepped(by steps: Int) -> Self {
        let distance = (noteIndex + 12 - root) % 12 + steps
        let carry = Int(floor(Double(distance) / 12))
        var next = selectingOctave(octaveShift + carry)
        next.noteIndex = (root + distance - 12 * carry) % 12
        return next
    }

    var rotation: Int { (root + 12 - noteIndex) % 12 * 30 }

    var rawValue: String { "\(rotation).0|\(octaveShift + 1)|\(isF ? "F" : "C")" }
}

/// Track finger motion continuously through the ±180° seam. A tap selects the
/// label under the finger, while a clockwise drag lowers the note at the top.
struct PitchPipeTurn {
    let origin: PitchPipeSetting
    private var last: Double
    private(set) var rotation = 0.0
    private var moved = false

    init(origin: PitchPipeSetting, start: Double) {
        self.origin = origin
        last = start
    }

    mutating func update(to angle: Double) {
        rotation += (angle - last).remainder(dividingBy: 360)
        last = angle
        if abs(rotation) >= 5 { moved = true }
    }

    var selection: PitchPipeSetting {
        origin.stepped(by: Int(((moved ? -rotation : last) / 30).rounded()))
    }
}
