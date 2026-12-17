import Foundation

func checkPianoLayout() {
    // Portrait reference is 1024 × 1366 pt at 2×. Heights include the strip.
    func layout(_ height: CGFloat, zoom: Int = 0, names: Bool = false, position: CGFloat = 0.5) -> PianoLayout {
        PianoLayout(width: 1024, height: height, zoom: zoom, names: names, position: position)
    }
    for (height, width) in [(187, 26), (300, 51), (302, 52), (312, 54), (417, 77)] {
        let keys = layout(CGFloat(height))
        precondition(keys.whiteWidth == CGFloat(width))
        precondition(keys.centre(26) - keys.whiteWidth / 2 == 512)
    }
    precondition(PianoLayout.dockedHeight(-100) == 187 && PianoLayout.dockedHeight(1000) == 417)
    precondition(PianoLayout.dockedHeight(.nan) == 302)
    let keys = layout(302)
    precondition(keys.whiteHeight == 232.5 && keys.blackHeight == 143)
    precondition(keys.blackWidth == 29 && keys.centre(16) == 18)
    precondition(abs(keys.thumbWidth(in: 808) - 323) < 2)
    let named = layout(302, names: true)
    precondition(named.whiteHeight == 203.5 && named.blackHeight == 124)
    for zoom in -3...3 {
        let scale = 1 + CGFloat(min(2, max(-2, zoom))) / 10
        precondition(layout(302, zoom: zoom).whiteWidth == 52 * scale)
    }
    precondition(keys.position(at: -10, in: 808) == 0 && keys.position(at: 900, in: 808) == 1)
    precondition(keys.position(at: 404, in: 808) == 0.5)
    precondition(layout(300, position: 0).centre(0) == 25.5)
    precondition(layout(300, position: 1).centre(51) == 998.5)
    let empty = PianoLayout(width: 0, height: 0, zoom: 0, names: false, position: 0)
    precondition(empty.thumbWidth(in: 0) == 0 && empty.position(at: 0, in: 0) == 0.5)
    var notes: [Int] = []
    for index in PianoLayout.whiteKeys {
        let white = PianoLayout.whiteNote(index)
        notes.append(white)
        if keys.blackCentre(after: index) != nil { notes.append(white + 1) }
    }
    precondition(notes == Array(21...108))
    precondition(PianoLayout.label(21) == "A0" && PianoLayout.label(108) == "C8")
    precondition(PianoLayout.label(61, spoken: true) == "C sharp 4")
    precondition(PianoLayout.pitches == 392...500)
    precondition(PianoLayout.tuningCents(at: 440) == 0)
    precondition(abs(PianoLayout.tuningCents(at: 441) - 3.93) < 0.01)
    precondition(PianoLayout.tuningCents(at: Int.min) == 0)
    print("PASS: 88-key layout, note labels, resizing, zoom, position and tuning conversion")
}
