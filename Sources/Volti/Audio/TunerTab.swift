import SwiftUI

private enum Needle {
    static let pivot = CGPoint(x: 160, y: 510)
    static let length: CGFloat = 181
    static let degreesPerCent = 0.4
}

struct TunerTab: View {
    @Environment(AudioToolsModel.self) private var audio

    private var angle: Double {
        guard let reading = audio.reading else { return 0 }
        return max(-50, min(50, reading.cents)) * Needle.degreesPerCent
    }

    private var isInTune: Bool { abs(audio.reading?.cents ?? 0) < 3 }

    private var readoutColor: Color { isInTune ? Theme.utility.accent : Theme.utility.mutedText }

    var body: some View {
        ZStack(alignment: .topLeading) {
            inputMenu
                .position(x: UtilityPanelMetrics.margin + 18, y: 96)

            noteDisplay

            Rectangle()
                .fill(Theme.utility.meterTrack)
                .frame(width: 1, height: 121)
                .position(x: Needle.pivot.x, y: 388)

            Capsule()
                .fill(readoutColor)
                .frame(width: 4, height: Needle.length)
                .offset(y: -Needle.length / 2)
                .rotationEffect(.degrees(angle), anchor: .center)
                .frame(width: 4, height: 0)
                .position(Needle.pivot)
                .animation(Motion.tunerNeedle, value: angle)
                .accessibilityHidden(true)

            Text(centsText)
                .font(.system(size: 15))
                .foregroundStyle(Theme.utility.captionText)
                .position(PolarPoint.point(centre: Needle.pivot, radius: Needle.length + 18, degrees: angle))
                .animation(Motion.tunerNeedle, value: angle)
                .accessibilityIdentifier("menu.metronome.tuner.cents")

            transposition
            reference

            if let message = audio.tunerMessage {
                Text(message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.utility.hintText)
                    .frame(width: 240)
                    .position(x: UtilityPanelMetrics.size.width / 2, y: 330)
            }
        }
        .frame(width: UtilityPanelMetrics.size.width, height: UtilityPanelMetrics.size.height)
        .onAppear { audio.startListening() }
        .onDisappear { audio.stopListening() }
    }

    private var centsText: String {
        guard let cents = audio.reading?.cents else { return "0" }
        let rounded = Int(cents.rounded())
        return rounded > 0 ? "+\(rounded)" : "\(rounded)"
    }

    private var noteDisplay: some View {
        let reading = audio.reading
        let ink = readoutColor
        return ZStack(alignment: .topLeading) {
            Text(reading?.letter ?? "A")
                .font(.system(size: 150, weight: .regular))
                .foregroundStyle(ink)
                .position(x: 160, y: 210)
                .accessibilityIdentifier("menu.metronome.tuner.note")
            Text(reading?.accidental ?? "")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(ink)
                .position(x: 242, y: 166)
            Text(reading.map { "\($0.octave)" } ?? "4")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Theme.utility.mutedText)
                .position(x: 241, y: 250)
        }
    }

    private var inputMenu: some View {
        Menu {
            Button {
                audio.selectInput(nil)
            } label: {
                if audio.preferredInputID == nil { Label("Automatic", systemImage: "checkmark") } else { Text("Automatic") }
            }
            ForEach(audio.availableInputs, id: \.uid) { port in
                Button {
                    audio.selectInput(port)
                } label: {
                    if audio.preferredInputID == port.uid { Label(port.portName, systemImage: "checkmark") } else { Text(port.portName) }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 13, weight: .bold))
                Image(systemName: "mic").font(.system(size: 24))
            }
            .foregroundStyle(Theme.utility.text)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Input")
        .accessibilityIdentifier("menu.metronome.tuner.input")
    }

    private var transposition: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(PitchName.transpositions[audio.transposition])
                .font(.system(size: 24, weight: .semibold))
                .accessibilityIdentifier("menu.metronome.tuner.transposition")
            PanelStepper(
                canDecrement: audio.transposition > 0, canIncrement: audio.transposition < 11,
                identifier: "menu.metronome.tuner.transposition"
            ) { audio.transposition += $0 }
        }
        .frame(width: 120, alignment: .leading)
        .position(x: UtilityPanelMetrics.margin + 60, y: 460)
    }

    private var reference: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Text(verbatim: "\(Int(audio.referenceA4)) Hz")
                .font(.system(size: 24, weight: .semibold))
                .accessibilityIdentifier("menu.metronome.tuner.reference")
            PanelStepper(
                canDecrement: audio.referenceA4 > 415, canIncrement: audio.referenceA4 < 466,
                identifier: "menu.metronome.tuner.reference"
            ) { audio.referenceA4 += Double($0) }
        }
        .frame(width: 120, alignment: .trailing)
        .position(x: UtilityPanelMetrics.size.width - UtilityPanelMetrics.margin - 60, y: 460)
    }
}
