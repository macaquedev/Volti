import SwiftUI

struct TrackAdjustment: View {
    @Bindable var player: LinkedTrack
    @State private var presented = false

    private var adjusted: Bool {
        player.settings.speedPercent != 100 || (!player.usesSystemPlayer && player.settings.pitchCents != 0)
    }

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "dial.low.fill").font(.system(size: 18))
        }
        .buttonStyle(TrackButtonStyle(selected: adjusted))
        .accessibilityLabel("Pitch and Speed")
        .accessibilityIdentifier("audio.adjustment")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                adjustment("Semitones", value: $player.settings.semitones, range: PlaybackSettings.semitoneRange)
                adjustment("Cents", value: $player.settings.cents, range: PlaybackSettings.centsRange)
                Rectangle().fill(.white.opacity(0.5)).frame(height: 0.5)
                    .padding(.top, 14).padding(.bottom, 7)
                adjustment("Speed", value: $player.settings.speedPercent, range: PlaybackSettings.speedPercentRange, suffix: "%")
                HStack(spacing: 20) {
                    preset("½×", percent: 50)
                    preset("¾×", percent: 75)
                    preset("1×", percent: 100)
                }
                .padding(.top, 21)
            }
            .foregroundStyle(.white)
            .tint(.white)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 19)
            .frame(idealWidth: 300, maxWidth: 300)
            .preferredColorScheme(.dark)
            .presentationBackground(Color(white: 0.5))
            .presentationCompactAdaptation(.popover)
        }
    }

    private func preset(_ title: String, percent: Int) -> some View {
        Button { player.settings.speedPercent = percent } label: {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 56, height: 32)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speed \(percent)%")
    }

    private func adjustment(
        _ title: String, value: Binding<Int>, range: ClosedRange<Int>, suffix: String = ""
    ) -> some View {
        let displayed = String(value.wrappedValue) + suffix
        let span = range.upperBound - range.lowerBound
        let fraction = CGFloat(value.wrappedValue - range.lowerBound) / CGFloat(span)
        return HStack(spacing: 20) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                VStack(spacing: 12) {
                    HStack {
                        Text(title)
                        Spacer()
                        Text(displayed).monospacedDigit()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .frame(height: 16)
                    Capsule().fill(.white.opacity(0.1))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: width * fraction)
                        }
                        .frame(height: 7)
                }
                .frame(width: width, height: 48)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let position = min(1, max(0, drag.location.x / width))
                    let next = range.lowerBound + Int((position * CGFloat(span)).rounded())
                    if next != value.wrappedValue { value.wrappedValue = next }
                })
            }
            .frame(height: 48)
            .accessibilityHidden(true)
            Stepper(title, value: value, in: range)
                .fixedSize()
                .labelsHidden()
                .accessibilityValue(displayed)
        }
        // The system player supports the three speed presets only.
        .disabled(player.usesSystemPlayer)
        .opacity(player.usesSystemPlayer ? 0.4 : 1)
    }
}
