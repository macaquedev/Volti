import SwiftUI

private enum PitchWheel {
    static let centre = CGPoint(x: 160, y: 287)
    static let centreWithSettings = CGPoint(x: 160, y: 167)
    static let radius: CGFloat = 150
    static let labelRadius: CGFloat = 100
    static let hubRadius: CGFloat = 42
    static let tipDistance: CGFloat = 66

    static func angle(at location: CGPoint) -> Double? {
        guard hypot(location.x - radius, location.y - radius) > hubRadius else { return nil }
        return PolarPoint.degrees(from: CGPoint(x: radius, y: radius), to: location)
    }
}

private struct TeardropShape: Shape {
    let hubRadius: CGFloat
    let tipDistance: CGFloat

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let tangent = acos(hubRadius / tipDistance)
        var path = Path()
        path.move(to: CGPoint(x: centre.x, y: centre.y - tipDistance))
        let steps = 48
        for step in 0...steps {
            let theta = tangent + (2 * .pi - 2 * tangent) * Double(step) / Double(steps)
            path.addLine(to: CGPoint(x: centre.x + hubRadius * sin(theta), y: centre.y - hubRadius * cos(theta)))
        }
        path.closeSubpath()
        return path
    }
}

struct PitchTab: View {
    @Environment(AudioToolsModel.self) private var audio
    @State private var showsSettings = false
    @State private var turn: PitchPipeTurn?
    @GestureState private var dragging = false

    private var wheelCentre: CGPoint { showsSettings ? PitchWheel.centreWithSettings : PitchWheel.centre }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !showsSettings { header }
            wheel
            gearButton
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 30, y: showsSettings ? 356 : 476)
            if showsSettings { settingsControls }
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .animation(Motion.pitchNote, value: showsSettings)
        .onDisappear { audio.stopPitch() }
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            Button { audio.setPitch(audio.pitch.changingPipe()) } label: {
                Text(audio.pitch.isF ? "F" : "C")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 58, height: 38)
                    .background(Theme.utility.control, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(audio.pitch.isF ? "F pitch pipe" : "C pitch pipe")
            .position(x: UtilityPanelMetrics.margin + 30, y: 98)
            .accessibilityIdentifier("menu.metronome.pitch.note")

            octaveControl
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 59, y: 98)
        }
    }

    private var octaveControl: some View {
        HStack(spacing: 0) {
            octaveButton(-1, "minus.circle", "Low octave", "octaveDown")
            octaveButton(0, "circle", "Middle octave", "octave")
            octaveButton(1, "plus.circle", "High octave", "octaveUp")
        }
        .font(.system(size: 16, weight: .medium))
        .buttonStyle(.plain)
        .frame(width: 116, height: 38)
        .background(Theme.utility.control, in: Capsule())
    }

    private func octaveButton(_ shift: Int, _ symbol: String, _ label: String, _ id: String) -> some View {
        let selected = (turn?.selection ?? audio.pitch).octaveShift == shift
        return Button { audio.setPitch(audio.pitch.selectingOctave(shift)) } label: {
            Image(systemName: symbol)
                .foregroundStyle(selected ? Theme.utility.text : Theme.utility.mutedText)
                .frame(width: shift == 0 ? 40 : 38, height: 38)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("menu.metronome.pitch.\(id)")
    }

    private var wheel: some View {
        ZStack {
            Circle()
                .fill(Theme.utility.dial)
                .frame(width: PitchWheel.radius * 2, height: PitchWheel.radius * 2)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($dragging) { _, active, _ in active = true }
                        .onChanged { update($0, commit: false) }
                        .onEnded { update($0, commit: true) })
                .onChange(of: dragging) { _, active in
                    if !active { turn = nil } // Also reset on cancellation.
                }
                .position(wheelCentre)
                .accessibilityElement()
                .accessibilityLabel("Note")
                .accessibilityValue(PitchName.sharps[audio.pitch.noteIndex])
                .accessibilityAdjustableAction { direction in
                    audio.setPitch(audio.pitch.stepped(by: direction == .increment ? 1 : -1))
                }
                .accessibilityIdentifier("menu.metronome.pitch.wheel")

            wheelFace
                .position(wheelCentre)
                .allowsHitTesting(false)

            TeardropShape(hubRadius: PitchWheel.hubRadius, tipDistance: PitchWheel.tipDistance)
                .fill(Theme.utility.pointer)
                .frame(width: PitchWheel.tipDistance * 2, height: PitchWheel.tipDistance * 2)
                .position(wheelCentre)
                .allowsHitTesting(false)

            Button { audio.togglePitch() } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.utility.text)
                    .frame(width: PitchWheel.hubRadius * 2, height: PitchWheel.hubRadius * 2)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(wheelCentre)
            .accessibilityLabel(audio.isPlayingTone ? "Stop" : "Play")
            .accessibilityIdentifier("menu.metronome.pitch.play")
        }
    }

    private var wheelFace: some View {
        let started = audio.pitchStarted
        return TimelineView(.animation(paused: started == nil)) { frame in
            let diameter = started.map { projectionDiameter(frame.date.timeIntervalSince($0)) } ?? 0
            let disk = Circle().frame(width: diameter, height: diameter)
            ZStack {
                disk.foregroundStyle(Theme.utility.accent)
                Theme.utility.text
                    .overlay { disk.foregroundStyle(.black) }
                    .mask { labels }
            }
        }
        .frame(width: PitchWheel.radius * 2, height: PitchWheel.radius * 2)
    }

    private var labels: some View {
        let centre = CGPoint(x: PitchWheel.radius, y: PitchWheel.radius)
        return ZStack {
            ForEach(0..<12, id: \.self) { index in
                let degrees = Double(index - audio.pitch.noteIndex) * 30 + (turn?.rotation ?? 0)
                noteLabel(index)
                    .rotationEffect(.degrees(degrees))
                    .position(PolarPoint.point(centre: centre, radius: PitchWheel.labelRadius, degrees: degrees))
            }
        }
    }

    /// A quick expansion from the hub, then a cubic decay fitted to the visible ring.
    private func projectionDiameter(_ elapsed: TimeInterval) -> CGFloat {
        let duration = PitchPlayback.duration
        let age = audio.repeatsTone ? elapsed.truncatingRemainder(dividingBy: duration) : elapsed
        guard age > 0, age < duration else { return 0 }
        let attack = 0.125
        let fraction: Double
        if age < attack {
            let remaining = 1 - age / attack
            fraction = 1 - remaining * remaining
        } else {
            let t = (age - attack) / (duration - attack)
            fraction = 1 - t * t * (2.5 - 1.5 * t)
        }
        return 2 * (PitchWheel.hubRadius + (PitchWheel.radius - PitchWheel.hubRadius) * fraction)
    }

    @ViewBuilder
    private func noteLabel(_ index: Int) -> some View {
        let name = PitchName.sharps[index]
        if name.count == 1 {
            Text(name).font(.system(size: 38, weight: .semibold, design: .rounded))
        } else {
            Text("#b")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .overlay {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 3))
                        path.addLine(to: CGPoint(x: 12, y: 0))
                        path.addLine(to: CGPoint(x: 24, y: 3))
                    }
                    .stroke(lineWidth: 1.5)
                    .frame(width: 24, height: 3)
                    .offset(y: 15)
                }
        }
    }

    private func update(_ value: DragGesture.Value, commit: Bool) {
        defer { if commit { turn = nil } }
        guard let start = PitchWheel.angle(at: value.startLocation),
              let angle = PitchWheel.angle(at: value.location) else { return }
        var draft = turn ?? PitchPipeTurn(origin: audio.pitch, start: start)
        guard audio.pitch == draft.origin else { return }
        draft.update(to: angle)
        if commit {
            if draft.selection != audio.pitch { audio.setPitch(draft.selection) }
        } else {
            turn = draft
        }
    }

    private var gearButton: some View {
        Button { showsSettings.toggle() } label: {
            Image(systemName: "gear")
                .font(.system(size: 24))
                .foregroundStyle(Theme.utility.text)
                .frame(width: 58, height: 38)
                .background(Theme.utility.control, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pitch settings")
        .accessibilityIdentifier("menu.metronome.pitch.settings")
    }

    private var settingsControls: some View {
        @Bindable var audio = audio
        let width = UtilityPanelMetrics.size.width
        let margin: CGFloat = 20
        return ZStack {
            Rectangle().fill(Theme.utility.mutedText.opacity(0.25)).frame(height: 1)
                .position(x: width / 2, y: 390)
            PanelSegmented(
                items: PitchButtonValue.Style.pipeSounds, selection: $audio.timbre, title: \.title,
                identifier: { "menu.metronome.pitch.sound.\($0.rawValue)" })
                .frame(width: width - 2 * margin)
                .position(x: width / 2, y: 425)
            HStack(spacing: 0) {
                modeButton(symbol: "arrow.right", repeats: false)
                modeButton(symbol: "arrow.triangle.2.circlepath", repeats: true)
            }
            .padding(3)
            .background(Theme.utility.control, in: Capsule())
            .position(x: margin + 47, y: 476)
            Text(verbatim: "\(Int(audio.referenceA4)) Hz").font(.system(size: 12))
                .position(x: width - margin - 125, y: 476)
            HStack(spacing: 0) {
                stepButton(symbol: "minus", delta: -1)
                Rectangle().fill(Theme.utility.mutedText.opacity(0.4)).frame(width: 1, height: 20)
                stepButton(symbol: "plus", delta: 1)
            }
            .background(Theme.utility.control, in: Capsule())
            .position(x: width - margin - 46.5, y: 476)
        }
    }

    private func modeButton(symbol: String, repeats: Bool) -> some View {
        Button { audio.repeatsTone = repeats } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 44, height: 25)
                .background(audio.repeatsTone == repeats ? Theme.utility.segmentSelection : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(repeats ? "Repeat" : "Play once")
        .accessibilityAddTraits(audio.repeatsTone == repeats ? .isSelected : [])
        .accessibilityIdentifier("menu.metronome.pitch.repeat.\(repeats)")
    }

    private func stepButton(symbol: String, delta: Double) -> some View {
        let target = audio.referenceA4 + delta
        return Button { audio.referenceA4 = target } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 46, height: 31)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!PitchPlayback.referenceRange.contains(target))
        .accessibilityLabel(delta < 0 ? "Lower reference pitch" : "Raise reference pitch")
        .accessibilityValue("\(Int(audio.referenceA4)) Hz")
        .accessibilityIdentifier("menu.metronome.pitch.reference.\(symbol)")
    }
}
