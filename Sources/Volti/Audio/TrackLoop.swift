import SwiftUI

struct TrackLoopButton: View {
    let player: LinkedTrack

    var body: some View {
        Button { player.settings.loopEnabled.toggle() } label: {
            Image(systemName: "repeat").font(.system(size: 18, weight: .semibold))
        }
        .buttonStyle(TrackButtonStyle(selected: player.settings.loopEnabled))
        .accessibilityLabel("Loop")
        .accessibilityAddTraits(player.settings.loopEnabled ? .isSelected : [])
    }
}

struct TrackLoop: View {
    let player: LinkedTrack
    @Binding var precision: Bool

    var body: some View {
        let loop = player.settings.loopEnabled
        let replay = player.settings.replayEnabled && !player.settings.marks.isEmpty
        HStack(spacing: 6) {
            TrackProgress(player: player)
            if loop {
                Button { precision = true } label: {
                    Image(systemName: "ellipsis").frame(width: 52, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Adjust loop")
            } else if replay {
                ReplayEditButton(player: player)
            }
        }
        .padding(.leading, 2)
        .padding(.trailing, loop || replay ? 8 : 14)
    }
}

private struct TrackProgress: View {
    let player: LinkedTrack
    @GestureState private var drag: DragGesture.Value?

    private func preview(_ value: DragGesture.Value?, width: CGFloat) -> (PlaybackSettings, Double) {
        var settings = player.settings
        let timeline = PlaybackTimeline(duration: player.duration)
        guard let value, width > 0 else { return (settings, player.time) }
        // Both pins begin at zero. The upper half grabs start, the lower half end.
        let upper = value.startLocation.y < 22
        let handles = settings.loopHandles(duration: player.duration)
        let handle = upper ? handles.lowerBound : handles.upperBound
        let x = timeline.fraction(at: handle) * width
        if settings.loopEnabled, abs(value.startLocation.x - x) <= 22, abs(value.startLocation.y - 22) > 4 {
            let time = timeline.time(at: (x + value.translation.width) / width)
            if upper { settings.setLoopStart(time, duration: player.duration) }
            else { settings.setLoopEnd(time, duration: player.duration) }
            return (settings, player.time)
        }
        return (settings, timeline.time(at: value.location.x / width))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let timeline = PlaybackTimeline(duration: player.duration)
            let (settings, time) = preview(drag, width: width)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.1)).frame(height: 7)
                Capsule().fill(.white).frame(width: timeline.fraction(at: time) * width, height: 7)
                if settings.replayEnabled {
                    ForEach(settings.marks) { mark in
                        Rectangle().fill(.white.opacity(0.65)).frame(width: 1, height: 10)
                            .offset(x: width * timeline.fraction(at: mark.time))
                    }
                }
                if settings.loopEnabled {
                    let handles = settings.loopHandles(duration: player.duration)
                    pin(upper: true).offset(x: width * timeline.fraction(at: handles.lowerBound) - 7)
                    pin(upper: false).offset(x: width * timeline.fraction(at: handles.upperBound) - 7)
                }
            }
            .frame(width: width, height: 44, alignment: .leading)
            .contentShape(Rectangle().inset(by: -5))
            .gesture(DragGesture(minimumDistance: 2)
                .updating($drag) { value, state, _ in state = value }
                .onEnded { value in
                    let (updated, target) = preview(value, width: width)
                    if updated != player.settings { player.settings = updated }
                    else if target != player.time { player.seek(target) }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue(PlaybackSettings.clock(time))
            .accessibilityAdjustableAction { direction in
                player.seek(timeline.precisionTime(from: player.time, translation: direction == .increment ? -100 : 100))
            }
        }
        .frame(height: 44)
    }

    private func pin(upper: Bool) -> some View {
        ZStack {
            Rectangle().frame(width: 2, height: 23).offset(y: upper ? -8 : 8)
            Circle().frame(width: 14, height: 14).offset(y: upper ? -20 : 20)
        }
        .foregroundStyle(.white)
    }
}

struct TrackLoopPrecision: View {
    let player: LinkedTrack
    @Binding var precision: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 18) {
                HStack(spacing: 16) {
                    endpoint(start: true)
                    endpoint(start: false)
                }
                .padding(.horizontal, 3)
                TrackProgress(player: player)
            }
            .padding(.top, 9)
            VStack(spacing: 8) {
                control("play.fill", "Play") { player.play() }
                control("pause.fill", "Pause") { player.pause() }
                control("ellipsis", "Close loop adjustments", selected: true) { precision = false }
            }
            .padding(.top, 13)
        }
        .padding(.leading, 22)
        .padding(.trailing, 12)
        .frame(height: 152, alignment: .top)
    }

    private func endpoint(start: Bool) -> some View {
        let timeline = PlaybackTimeline(duration: player.duration)
        let time = Binding<Double>(get: {
            let handles = player.settings.loopHandles(duration: player.duration)
            return start ? handles.lowerBound : handles.upperBound
        }, set: { value in
            if start { player.settings.setLoopStart(value, duration: player.duration) }
            else { player.settings.setLoopEnd(value, duration: player.duration) }
        })
        return VStack(spacing: 0) {
            Text(PlaybackSettings.clock(time.wrappedValue, precision: true))
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, minHeight: 39)
                .overlay(alignment: .leading) {
                    Button { time.wrappedValue = player.time } label: {
                        Image(systemName: "plus").frame(width: 44, height: 39).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(start ? "Set start to current position" : "Set end to current position")
                }
                .offset(y: -1.5)
            PlaybackRuler(timeline: timeline, time: time)
                .frame(height: 34)
                .accessibilityLabel(start ? "Loop start" : "Loop end")
        }
    }

    private func control(_ symbol: String, _ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21))
                .foregroundStyle(selected ? .black : .white)
                .frame(width: 44, height: 44)
                .background(selected ? Color.white : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The ruler moves under a fixed cursor, one point per hundredth of a second.
struct PlaybackRuler: View {
    let timeline: PlaybackTimeline
    @Binding var time: Double
    var showsTicks = true
    @State private var origin: Double?

    var body: some View {
        let spacing = PlaybackTimeline.precisionPointsPerSecond
        let phase = time.truncatingRemainder(dividingBy: 1) * spacing
        Canvas { context, size in
            guard showsTicks else { return }
            let count = Int(ceil(size.width / spacing)) + 1
            for i in -count...count {
                let x = size.width / 2 + Double(i) * spacing - phase
                for j in 0..<10 {
                    let rect = CGRect(x: x + Double(j) * spacing / 10, y: 4, width: 1, height: max(0, size.height - 8))
                    context.fill(Path(rect), with: .color(.black.opacity(j == 0 ? 0.32 : 0.09)))
                }
            }
        }
        .background(showsTicks ? Color(white: 0.5) : Theme.panel.field)
        .overlay { Rectangle().fill(Color(red: 0.92, green: 0.77, blue: 0.37)).frame(width: 2) }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { value in
                if origin == nil { origin = time }
                time = timeline.precisionTime(from: origin ?? time, translation: value.translation.width)
            }
            .onEnded { _ in origin = nil })
        .accessibilityElement()
        .accessibilityValue(PlaybackSettings.clock(time, precision: true))
        .accessibilityAdjustableAction { direction in
            time = timeline.precisionTime(from: time, translation: direction == .increment ? -1 : 1)
        }
    }
}
