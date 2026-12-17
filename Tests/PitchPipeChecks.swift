func checkPitchPipe() {
    let middle = PitchPipeSetting()
    precondition(middle.rawValue == "0.0|1|C" && middle.midiNote == 60)
    for pipe in ["C", "F"] {
        for octave in 0...2 {
            for step in 0..<12 {
                let raw = "\(step * 30).0|\(octave)|\(pipe)"
                let pitch = PitchPipeSetting(rawValue: raw)!
                precondition(pitch.rawValue == raw)
                precondition(pitch.isF == (pipe == "F") && pitch.octaveShift == octave - 1)
                let midi = (pipe == "F" ? 53 : 60) + (octave - 1) * 12 + (12 - step) % 12
                precondition(pitch.midiNote == midi && pitch.noteIndex == midi % 12)
                precondition(pitch.changingPipe().changingPipe() == pitch)
            }
        }
    }

    for bad in ["", "0.0|1", "0|1|C", "00.0|1|C", "0.00|1|C", "0,0|1|C", "30.5|1|C",
                "-30.0|1|C", "31.0|1|C", "360.0|1|C", "0.0|3|C", "0.0|-1|C", "0.0|01|F",
                "0.0||C", "0.0|1|D", "0.0|1|f", "0.0|1|C|", "0.0|1|C\n", " 0.0|1|C"] {
        precondition(PitchPipeSetting(rawValue: bad) == nil)
    }
    precondition(PitchPipeSetting(noteIndex: 12, octaveShift: 0, isF: false) == nil)
    precondition(PitchPipeSetting(noteIndex: 1, octaveShift: -2, isF: true) == nil)

    let lowA = PitchPipeSetting(rawValue: "90.0|0|C")!
    let d = lowA.changingPipe().selectingOctave(0)
    precondition(d.noteIndex == 2 && d.rawValue == "90.0|1|F")
    precondition(PitchPipeTurn(origin: lowA, start: 90).selection == middle)
    let lowB = PitchPipeTurn(origin: middle, start: -30).selection
    precondition(lowB.noteIndex == 11 && lowB.octaveShift == -1 && lowB.stepped(by: 1) == middle)
    precondition(middle.selectingOctave(1).rawValue == "0.0|2|C")

    let sharp = PitchPipeSetting(rawValue: "330.0|1|C")!
    var turn = PitchPipeTurn(origin: sharp, start: 0)
    turn.update(to: 90)
    precondition(turn.selection.noteIndex == 10 && turn.selection.octaveShift == -1)
    turn.update(to: 0)
    precondition(turn.selection == sharp)
    var seam = PitchPipeTurn(origin: middle, start: 165)
    seam.update(to: -165)
    precondition(seam.rotation == 30 && seam.selection == lowB)
    seam.update(to: 165)
    precondition(seam.selection == middle)
    // An explicit note and bank override the pipe for one sound only.
    let play = { (button: PitchButtonValue?) in
        PitchPlayback(pipe: lowA, sound: .clarinet, repeats: true, button: button)
    }
    precondition(play(nil).midiNote == 57 && play(nil).style == .clarinet && play(nil).repeats)
    precondition(play(PitchButtonValue()) == play(nil))
    let piano = play(PitchButtonValue(pitchClass: 1, octaveShift: 1, style: .piano))
    precondition(piano.midiNote == 73 && piano.endsAutomatically && piano.style == .piano)
    precondition(play(PitchButtonValue(style: .tone)).midiNote == 57)
    precondition(play(PitchButtonValue(pitchClass: 2)).style == .clarinet)
    precondition(play(nil).midiNote == 57 && play(nil).style == .clarinet)
    let banks = PitchButtonValue.Style.pipeSounds
    precondition(banks == [.clarinet, .piano, .tone])
    for style in PitchButtonValue.Style.allCases {
        let playback = PitchPlayback(pipe: lowA, sound: .piano, repeats: false,
                                     button: PitchButtonValue(style: style))
        precondition(playback.endsAutomatically == banks.contains(playback.style))
        precondition(playback.style != .default && playback.style.harmonics.reduce(0, +) > 0)
    }
    precondition(PitchPlayback.referenceRange == 400...500 && PitchPlayback.duration == 3)
    print("Pitch wheel, octave rollover, button overrides and playback checks passed")
}
