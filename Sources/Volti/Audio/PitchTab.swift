import SwiftUI

private enum PitchWheel {
    static let centre = CGPoint(x: 160, y: 287)
    static let radius: CGFloat = 151
    static let labelRadius: CGFloat = 100
    static let hubRadius: CGFloat = 42
    static let tipDistance: CGFloat = 66
    static let octaves = 1...7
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

    var body: some View {
        @Bindable var audio = audio
        ZStack(alignment: .topLeading) {
            Text(PitchName.sharps[audio.pitchNote])
                .font(.system(size: 20, weight: .medium))
                .frame(width: 56, height: 35)
                .background(Theme.utility.control, in: Capsule())
                .position(x: UtilityPanelMetrics.margin + 30, y: 97)
                .accessibilityIdentifier("menu.metronome.pitch.note")

            octaveControl
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 57, y: 97)

            wheel

            settingsMenu
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 30, y: 477)
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .onDisappear { audio.stopPitch() }
    }

    private var octaveControl: some View {
        HStack(spacing: 6) {
            Button { audio.pitchOctave -= 1 } label: { Image(systemName: "minus.circle") }
                .disabled(audio.pitchOctave <= PitchWheel.octaves.lowerBound)
                .accessibilityLabel("Octave down")
                .accessibilityIdentifier("menu.metronome.pitch.octaveDown")
            Button { audio.pitchOctave = 4 } label: {
                ZStack {
                    Image(systemName: "circle").font(.system(size: 24, weight: .regular)).foregroundStyle(Theme.utility.text)
                    if audio.pitchOctave != 4 {
                        Text(verbatim: "\(audio.pitchOctave)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.utility.text)
                    }
                }
            }
            .accessibilityLabel("Octave \(audio.pitchOctave)")
            .accessibilityIdentifier("menu.metronome.pitch.octave")
            Button { audio.pitchOctave += 1 } label: { Image(systemName: "plus.circle") }
                .disabled(audio.pitchOctave >= PitchWheel.octaves.upperBound)
                .accessibilityLabel("Octave up")
                .accessibilityIdentifier("menu.metronome.pitch.octaveUp")
        }
        .font(.system(size: 20))
        .foregroundStyle(Theme.utility.mutedText)
        .buttonStyle(.plain)
        .frame(width: 114, height: 35)
        .background(Theme.utility.control, in: Capsule())
    }

    private var wheel: some View {
        ZStack {
            Circle()
                .fill(Theme.utility.dial)
                .frame(width: PitchWheel.radius * 2, height: PitchWheel.radius * 2)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { select(at: $0.location, startPlaying: false) }
                        .onEnded { select(at: $0.location, startPlaying: true) })
                .position(PitchWheel.centre)
                .accessibilityElement()
                .accessibilityLabel("Note")
                .accessibilityValue(PitchName.sharps[audio.pitchNote])
                .accessibilityAdjustableAction { direction in
                    audio.pitchNote = (audio.pitchNote + (direction == .increment ? 1 : 11)) % 12
                }
                .accessibilityIdentifier("menu.metronome.pitch.wheel")

            ForEach(0..<12, id: \.self) { index in
                noteLabel(index)
                    .rotationEffect(.degrees(Double(index) * 30))
                    .position(PolarPoint.point(centre: PitchWheel.centre, radius: PitchWheel.labelRadius, degrees: Double(index) * 30))
                    .allowsHitTesting(false)
            }

            TeardropShape(hubRadius: PitchWheel.hubRadius, tipDistance: PitchWheel.tipDistance)
                .fill(Theme.utility.pointer)
                .frame(width: PitchWheel.tipDistance * 2, height: PitchWheel.tipDistance * 2)
                .rotationEffect(.degrees(Double(audio.pitchNote) * 30))
                .animation(.spring(duration: 0.3), value: audio.pitchNote)
                .position(PitchWheel.centre)
                .allowsHitTesting(false)

            Button { audio.togglePitch() } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(audio.isPlayingTone ? Theme.utility.accent : Theme.utility.text)
                    .symbolEffect(.variableColor.iterative, isActive: audio.isPlayingTone)
                    .frame(width: PitchWheel.hubRadius * 2, height: PitchWheel.hubRadius * 2)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(PitchWheel.centre)
            .accessibilityLabel(audio.isPlayingTone ? "Stop" : "Play")
            .accessibilityIdentifier("menu.metronome.pitch.play")
        }
    }

    @ViewBuilder
    private func noteLabel(_ index: Int) -> some View {
        let name = PitchName.sharps[index]
        if name.count == 1 {
            Text(name).font(.system(size: 38, weight: .bold))
        } else {
            Text("#b").font(.system(size: 18, weight: .bold))
        }
    }

    private func select(at location: CGPoint, startPlaying: Bool) {
        let centre = CGPoint(x: PitchWheel.radius, y: PitchWheel.radius)
        let distance = hypot(location.x - centre.x, location.y - centre.y)
        guard distance > PitchWheel.hubRadius else { return }
        var angle = PolarPoint.degrees(from: centre, to: location)
        if angle < 0 { angle += 360 }
        let index = Int((angle / 30).rounded()) % 12
        if audio.pitchNote != index { audio.pitchNote = index }
        if startPlaying && !audio.isPlayingTone { audio.togglePitch() }
    }

    private var settingsMenu: some View {
        @Bindable var audio = audio
        return Menu {
            Picker("Sound", selection: $audio.timbre) {
                ForEach(ToneTimbre.allCases) { Text($0.title).tag($0) }
            }
            Picker("Reference", selection: $audio.referenceA4) {
                ForEach(Array(stride(from: 415.0, through: 466.0, by: 1)), id: \.self) { value in
                    Text(verbatim: "A = \(Int(value)) Hz").tag(value)
                }
            }
            .pickerStyle(.menu)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 24))
                .foregroundStyle(Theme.utility.text)
                .frame(width: 46, height: 46)
                .background(Theme.utility.control, in: Circle())
        }
        .accessibilityLabel("Pitch settings")
        .accessibilityIdentifier("menu.metronome.pitch.settings")
    }
}
