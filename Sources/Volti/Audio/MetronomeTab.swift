import SwiftUI
import AVFoundation

private enum Wheel {
    static let centre = CGPoint(x: 160, y: 262)
    static let outerRadius: CGFloat = 148
    static let innerRadius: CGFloat = 79
    static let trackRadius: CGFloat = 114
    static let knobRadius: CGFloat = 25.5
    static let degreesPerBeat = 6.0
    static let plusAngle = -21.0
    static let minusAngle = -83.0
}

private struct RingShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        let inset = (rect.width / 2) - Wheel.innerRadius
        path.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
        return path
    }
}

struct MetronomeTab: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(AudioToolsModel.self) private var audio
    @State private var lastDragAngle: Double?
    @State private var dragRemainder = 0.0
    @State private var flash = false
    @State private var needleSwungOut = false
    @State private var editingTempo = false
    @State private var tempoText = ""
    @State private var enteringBeats = false
    @State private var beatCount = ""
    @State private var stereoOutput = false

    private func refreshRoute() {
        stereoOutput = AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            [.headphones, .lineOut, .bluetoothA2DP, .usbAudio].contains($0.portType)
        }
        if !stereoOutput { audio.channel = .both }
    }

    var body: some View {
        @Bindable var audio = audio
        ZStack(alignment: .topLeading) {
            wheel
            readouts
            if stereoOutput {
                Menu {
                    Picker("Channel", selection: $audio.channel) {
                        ForEach(ClickChannel.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                } label: {
                    Image(systemName: "headphones").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Channel")
                .position(x: 286, y: 70)
            }
            PanelSegmented(
                items: MetronomeMode.allCases, selection: $audio.mode, title: \.title,
                identifier: { "menu.metronome.mode.\($0.rawValue)" })
                .frame(width: UtilityPanelMetrics.size.width - 2 * UtilityPanelMetrics.margin)
                .position(x: UtilityPanelMetrics.size.width / 2, y: 484.5)
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .onAppear(perform: refreshRoute)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in refreshRoute() }
        .onChange(of: audio.beatPulse) {
            flash = true
            withAnimation(Motion.metronomeFlash) { flash = false }
            if audio.mode != .off || audio.isCountingIn {
                withAnimation(.easeInOut(duration: 60 / audio.playbackTempo)) { needleSwungOut.toggle() }
            }
        }
        .onChange(of: audio.mode != .off || audio.isCountingIn) {
            if audio.mode == .off && !audio.isCountingIn { needleSwungOut = false }
        }
        .alert("Tempo", isPresented: $editingTempo) {
            TextField("Beats per minute", text: $tempoText).keyboardType(.numberPad).alertTextField()
            Button("Cancel", role: .cancel) {}
            Button("Set") {
                if let value = Double(tempoText), value.isFinite {
                    audio.tempo = MetronomePlayback.bounded(value)
                }
            }
        }
    }

    private var wheel: some View {
        ZStack {
            RingShape()
                .fill(scheme == .dark ? Theme.utility.control : Theme.utility.ring, style: FillStyle(eoFill: true))
                .frame(width: Wheel.outerRadius * 2, height: Wheel.outerRadius * 2)
                .contentShape(RingShape(), eoFill: true)
                .gesture(jogGesture)
                .position(Wheel.centre)
                .accessibilityElement()
                .accessibilityLabel("Tempo wheel")
                .accessibilityValue("\(Int(audio.tempo)) beats per minute")
                .accessibilityAdjustableAction { direction in
                    audio.nudgeTempo(by: direction == .increment ? 1 : -1)
                }
                .accessibilityIdentifier("menu.metronome.wheel")

            Button { audio.tap() } label: {
                Circle()
                    .fill(flash ? (audio.lastBeatWasDownbeat ? Theme.utility.downbeatFlash : Theme.utility.beatFlash) : Theme.utility.background)
                    .frame(width: Wheel.innerRadius * 2, height: Wheel.innerRadius * 2)
                    .overlay(Text("Tap").font(.system(size: 13)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(Wheel.centre)
            .accessibilityIdentifier("menu.metronome.tap")

            stepButton(symbol: "plus", angle: Wheel.plusAngle, delta: 1, identifier: "menu.metronome.plus")
            stepButton(symbol: "minus", angle: Wheel.minusAngle, delta: -1, identifier: "menu.metronome.minus")

            Circle()
                .fill(Theme.utility.knob)
                .frame(width: Wheel.knobRadius * 2, height: Wheel.knobRadius * 2)
                .overlay(
                    Capsule().fill(Color.white.opacity(0.4))
                        .frame(width: 44, height: 3)
                        .rotationEffect(.degrees(needleSwungOut ? -120 : -60)))
                .position(PolarPoint.point(centre: Wheel.centre, radius: Wheel.trackRadius, degrees: audio.knobAngle))
                .allowsHitTesting(false)
        }
    }

    private func stepButton(symbol: String, angle: Double, delta: Double, identifier: String) -> some View {
        Button { audio.nudgeTempo(by: delta) } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .regular))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .position(PolarPoint.point(centre: Wheel.centre, radius: Wheel.trackRadius, degrees: angle))
        .accessibilityIdentifier(identifier)
    }

    private var jogGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let ringCentre = CGPoint(x: Wheel.outerRadius, y: Wheel.outerRadius)
                let angle = PolarPoint.degrees(from: ringCentre, to: value.location)
                if let lastDragAngle {
                    var delta = angle - lastDragAngle
                    if delta > 180 { delta -= 360 }
                    if delta < -180 { delta += 360 }
                    dragRemainder += delta
                    let steps = (dragRemainder / Wheel.degreesPerBeat).rounded(.towardZero)
                    if steps != 0 {
                        audio.nudgeTempo(by: steps)
                        dragRemainder -= steps * Wheel.degreesPerBeat
                    }
                }
                lastDragAngle = angle
                audio.knobAngle = angle
            }
            .onEnded { _ in
                lastDragAngle = nil
                dragRemainder = 0
            }
    }

    private var readouts: some View {
        @Bindable var audio = audio
        let width = UtilityPanelMetrics.size.width
        let margin = UtilityPanelMetrics.margin
        return ZStack(alignment: .topLeading) {
            Menu {
                Picker("Beats per measure", selection: $audio.beatsPerMeasure) {
                    ForEach(1...12, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                }
            } label: {
                Readout(value: "\(audio.beatsPerMeasure)", caption: "/" + Self.spelled(audio.beatsPerMeasure), alignment: .leading)
            }
            .accessibilityIdentifier("menu.metronome.beatsPerMeasure")
            .position(x: margin + 40, y: 118)

            Button {
                tempoText = "\(Int(audio.tempo))"
                editingTempo = true
            } label: {
                Readout(value: "\(Int(audio.tempo))", caption: "/minute", alignment: .trailing)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.metronome.tempo")
            .position(x: width - margin - 40, y: 118)

            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    Button("Set Beats or Measures") {
                        beatCount = String(audio.autoturnBeats)
                        enteringBeats = true
                    }
                    Button("Reset") { audio.autoturnBeats = 0 }
                } label: {
                    Readout(value: "\(audio.autoturnBeats)", caption: "#beats", alignment: .leading)
                }
                .accessibilityIdentifier("menu.metronome.autoturnBeats")
                .alert("Autoturn", isPresented: $enteringBeats) {
                    TextField("Count", text: $beatCount).keyboardType(.numberPad).alertTextField()
                    Button("Beats") { audio.autoturnBeats = count }
                    Button("Measures") { audio.autoturnBeats = count * max(1, audio.beatsPerMeasure) }
                    Button("Cancel", role: .cancel) {}
                }
                PillButton(title: "Autoturn", isOn: audio.autoturnEnabled, identifier: "menu.metronome.autoturn") {
                    audio.autoturnEnabled.toggle()
                }
            }
            .frame(width: 120, alignment: .leading)
            .position(x: margin + 60, y: 408)

            VStack(alignment: .trailing, spacing: 4) {
                Menu {
                    Picker("Count-in measures", selection: $audio.countInMeasures) {
                        ForEach(0...8, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                } label: {
                    Readout(value: "\(audio.countInMeasures)", caption: "#measures", alignment: .trailing)
                }
                .accessibilityIdentifier("menu.metronome.countInMeasures")
                PillButton(title: "Count In", isOn: audio.isCountingIn, identifier: "menu.metronome.countIn") {
                    audio.startCountIn()
                }
            }
            .frame(width: 120, alignment: .trailing)
            .position(x: width - margin - 60, y: 408)
        }
        .frame(width: width, height: UtilityPanelMetrics.size.height)
    }

    private var count: Int { max(0, min(99999, Int(beatCount) ?? 0)) }

    private static func spelled(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "en")
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }
}

private struct Readout: View {
    let value: String
    let caption: String
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: -4) {
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(Theme.utility.text)
        .frame(width: 80, alignment: alignment == .leading ? .leading : .trailing)
        .contentShape(Rectangle())
    }
}

private struct PillButton: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let isOn: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? Theme.utility.toggleOnText : Theme.utility.text)
                .frame(width: 73.5, height: 24)
                .background(isOn ? Theme.utility.toggleOn : (scheme == .dark ? Theme.utility.control : Theme.utility.ring), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}
