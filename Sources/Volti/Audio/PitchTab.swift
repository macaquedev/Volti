import SwiftUI

private enum PitchWheel {
    static let centre = CGPoint(x: 160, y: 287)
    static let centreWithSettings = CGPoint(x: 160, y: 166)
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
    @State private var showsSettings = false

    private var wheelCentre: CGPoint { showsSettings ? PitchWheel.centreWithSettings : PitchWheel.centre }

    var body: some View {
        @Bindable var audio = audio
        ZStack(alignment: .topLeading) {
            if !showsSettings { header }
            wheel
            gearButton
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 30, y: showsSettings ? 355 : 477)
            if showsSettings { settingsControls }
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .animation(Motion.pitchNote, value: showsSettings)
        .onDisappear { audio.stopPitch() }
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            Text(PitchName.sharps[audio.pitchNote])
                .font(.system(size: 20, weight: .medium))
                .frame(width: 56, height: 35)
                .background(Theme.utility.control, in: Capsule())
                .position(x: UtilityPanelMetrics.margin + 30, y: 97)
                .accessibilityIdentifier("menu.metronome.pitch.note")

            octaveControl
                .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 57, y: 97)
        }
    }

    private var octaveControl: some View {
        HStack(spacing: 6) {
            Button { audio.pitchOctave -= 1 } label: { Image(systemName: "minus.circle") }
                .disabled(audio.pitchOctave <= PitchWheel.octaves.lowerBound)
                .accessibilityLabel("Octave down")
                .accessibilityIdentifier("menu.metronome.pitch.octaveDown")
            Button { audio.pitchOctave = 3 } label: {
                ZStack {
                    Image(systemName: "circle").font(.system(size: 24, weight: .regular)).foregroundStyle(Theme.utility.text)
                    if audio.pitchOctave != 3 {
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
                .position(wheelCentre)
                .accessibilityElement()
                .accessibilityLabel("Note")
                .accessibilityValue(PitchName.sharps[audio.pitchNote])
                .accessibilityAdjustableAction { direction in
                    audio.pitchNote = (audio.pitchNote + (direction == .increment ? 1 : 11)) % 12
                }
                .accessibilityIdentifier("menu.metronome.pitch.wheel")

            ForEach(0..<12, id: \.self) { index in
                let degrees = Double(index - audio.pitchNote) * 30
                noteLabel(index)
                    .rotationEffect(.degrees(degrees))
                    .position(PolarPoint.point(centre: wheelCentre, radius: PitchWheel.labelRadius, degrees: degrees))
                    .allowsHitTesting(false)
            }
            .animation(Motion.pitchNote, value: audio.pitchNote)

            TeardropShape(hubRadius: PitchWheel.hubRadius, tipDistance: PitchWheel.tipDistance)
                .fill(Theme.utility.pointer)
                .frame(width: PitchWheel.tipDistance * 2, height: PitchWheel.tipDistance * 2)
                .position(wheelCentre)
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
            .position(wheelCentre)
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
        let index = (audio.pitchNote + Int((angle / 30).rounded())) % 12
        if audio.pitchNote != index { audio.pitchNote = index }
        if startPlaying && !audio.isPlayingTone { audio.togglePitch() }
    }

    private var gearButton: some View {
        Button { showsSettings.toggle() } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 24))
                .foregroundStyle(Theme.utility.text)
                .frame(width: 46, height: 46)
                .background(Theme.utility.control, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pitch settings")
        .accessibilityIdentifier("menu.metronome.pitch.settings")
    }

    private var settingsControls: some View {
        @Bindable var audio = audio
        let width = UtilityPanelMetrics.size.width
        let margin = UtilityPanelMetrics.margin
        return ZStack {
            Rectangle().fill(Theme.utility.mutedText.opacity(0.25)).frame(height: 1)
                .position(x: width / 2, y: 390)
            PanelSegmented(
                items: ToneTimbre.allCases, selection: $audio.timbre, title: \.title,
                identifier: { "menu.metronome.pitch.sound.\($0.rawValue)" })
                .frame(width: width - 2 * margin)
                .position(x: width / 2, y: 423)
            HStack(spacing: 0) {
                modeButton(symbol: "arrow.right", repeats: false)
                modeButton(symbol: "arrow.triangle.2.circlepath", repeats: true)
            }
            .padding(3)
            .background(Theme.utility.control, in: Capsule())
            .position(x: margin + 52, y: 473)
            Text(verbatim: "\(Int(audio.referenceA4)) Hz").font(.system(size: 15))
                .position(x: width - margin - 135, y: 473)
            HStack(spacing: 0) {
                stepButton(symbol: "minus", delta: -1)
                Rectangle().fill(Theme.utility.mutedText.opacity(0.4)).frame(width: 1, height: 20)
                stepButton(symbol: "plus", delta: 1)
            }
            .background(Theme.utility.control, in: Capsule())
            .position(x: width - margin - 44, y: 473)
        }
    }

    private func modeButton(symbol: String, repeats: Bool) -> some View {
        Button { audio.repeatsTone = repeats } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 48, height: 34)
                .background(audio.repeatsTone == repeats ? Theme.utility.segmentSelection : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.metronome.pitch.repeat.\(repeats)")
    }

    private func stepButton(symbol: String, delta: Double) -> some View {
        Button { audio.referenceA4 = min(466, max(415, audio.referenceA4 + delta)) } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menu.metronome.pitch.reference.\(symbol)")
    }
}
