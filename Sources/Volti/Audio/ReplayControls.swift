import SwiftUI

struct ReplayControls: View {
    let player: LinkedTrack
    let reader: ReaderModel
    @Environment(ShellModel.self) private var shell
    @State private var confirming = false

    var body: some View {
        Button {
            if player.settings.marks.isEmpty {
                confirming = true
            } else {
                player.settings.replayEnabled.toggle()
            }
        } label: {
            Image(systemName: "arrow.uturn.right.square.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 19, height: 19)
        }
        .buttonStyle(TrackButtonStyle(selected: player.settings.replayEnabled))
        .accessibilityLabel("Replay")
        .accessibilityValue(player.settings.replayEnabled ? "On" : "Off")
        .background {
            PanelPrompt(isPresented: $confirming, title: "Replay", message: """
                Record your page turns while listening to this audio track for use during subsequent plays.

                To begin, listen to this audio track and turn pages when appropriate.
                """, action: "Begin") { _ in begin() }
                .frame(width: 0, height: 0)
        }
    }

    private func begin() {
        guard shell.linkedTrack === player, player.settings.marks.isEmpty else { return }
        player.pause()
        player.recordingTurns = true
        player.seek(0)
        player.play()
        guard player.playing else {
            player.recordingTurns = false
            return
        }
        var settings = player.settings
        settings.record(page: reader.physicalPage, at: 0)
        settings.replayEnabled = true
        player.settings = settings
        withAnimation(Motion.chrome) { shell.controlsVisible = false }
    }
}

struct ReplayStopButton: View {
    let player: LinkedTrack

    var body: some View {
        Button {
            player.pause()
            player.seek(0)
            player.recordingTurns = false
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22.5, height: 22.5)
                .background(Color(red: 0.2, green: 0.46, blue: 0.63), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop recording page turns")
    }
}

struct ReplayEditButton: View {
    let player: LinkedTrack
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.white)
                .frame(width: 52, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit Replay")
        .fullScreenCover(isPresented: $editing) {
            ReplayEditor(player: player).panelOverlay()
        }
    }
}

private struct ReplayEditor: View {
    let player: LinkedTrack
    @Environment(\.dismiss) private var dismiss
    @State private var original: [PlaybackSettings.Mark]
    @State private var marks: [PlaybackSettings.Mark]
    @State private var selected: UUID?
    @State private var time: Double
    @State private var enteringTime = false

    init(player: LinkedTrack) {
        self.player = player
        let stored = player.settings.marks
        _original = State(initialValue: stored)
        _marks = State(initialValue: stored)
        _selected = State(initialValue: stored.first?.id)
        _time = State(initialValue: stored.first?.time ?? 0)
    }

    private var timeline: PlaybackTimeline { PlaybackTimeline(duration: player.duration) }
    private var current: PlaybackSettings.Mark? { marks.first { $0.id == selected } }
    private var canEditTime: Bool { (current?.time ?? 0) > 0 && timeline.duration > 0 }
    private var changed: Bool { (current?.time ?? 0) != time }
    private var clock: String { PlaybackSettings.clock(time, precision: true) }

    var body: some View {
        CenteredCard(width: 580, height: 660) {
            VStack(spacing: 0) {
                HStack {
                    Button(role: .destructive) {
                        marks.removeAll()
                        select(nil)
                    } label: {
                        Text("Clear")
                            .foregroundStyle(Theme.status.destructive)
                            .frame(width: 74, height: 44)
                            .background(Theme.panel.selectedRow, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(marks.isEmpty)
                    Spacer()
                    FilledCheckButton(label: "Save") {
                        if marks != original {
                            player.settings.applyReplayEdits(marks, original: original)
                        }
                        dismiss()
                    }
                }
                .padding(10)
                Divider().padding(.leading, 59).padding(.trailing, 16)
                List(marks) { mark in
                    row(mark)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                footer.disabled(!canEditTime)
            }
        }
        .ignoresSafeArea(.container)
        .background(Theme.panel.scrim.ignoresSafeArea())
    }

    private func select(_ mark: PlaybackSettings.Mark?) {
        selected = mark?.id
        time = mark?.time ?? 0
    }

    private func set(_ value: Double) {
        guard value > 0, let index = marks.firstIndex(where: { $0.id == selected }) else { return }
        time = value
        marks[index].time = value
        marks.sort { $0.time < $1.time }
    }

    private func row(_ mark: PlaybackSettings.Mark) -> some View {
        Button { select(mark) } label: {
            HStack(spacing: 0) {
                Image(systemName: "ipad")
                    .font(.system(size: 21))
                    .foregroundStyle(Theme.panel.accent)
                    .frame(width: 59)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Page \(mark.page + 1)").foregroundStyle(Theme.panel.primaryText)
                    Text(mark.time == 0 ? "Start" : PlaybackSettings.clock(mark.time, precision: true))
                        .font(.caption).foregroundStyle(Theme.panel.secondaryText)
                }
                Spacer()
            }
            .frame(height: 66)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(selected == mark.id ? Theme.panel.selectedRow : Color.clear)
        .swipeActions {
            if mark.time > 0 {
                DeleteSwipeButton {
                    marks.removeAll { $0.id == mark.id }
                    if selected == mark.id { select(marks.first) }
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button { enteringTime = true } label: {
                    Text(clock).italic(changed).monospacedDigit()
                }
                PlaybackRuler(timeline: timeline, time: $time, showsTicks: false)
                    .frame(height: 30)
                Button("Set") { set(time) }
                    .disabled(!changed || time == 0)
            }
            .buttonStyle(ReplayTimeButtonStyle())
            .font(.footnote)
            .padding(16)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(canEditTime ? 0.1 : 0.05)).frame(height: 7)
                    Capsule().frame(width: proxy.size.width * timeline.fraction(at: time), height: 7)
                    ForEach(marks) { mark in
                        Rectangle().fill(.primary.opacity(0.5)).frame(width: 1, height: 22)
                            .offset(x: proxy.size.width * timeline.fraction(at: mark.time))
                    }
                }
                .frame(height: 30)
                .contentShape(Rectangle())
                .gesture(DragGesture().onChanged { gesture in
                    time = timeline.time(at: gesture.location.x / max(1, proxy.size.width))
                })
            }
            .padding(.horizontal, 10)
        }
        .foregroundStyle(Theme.panel.primaryText)
        .frame(height: 108)
        .background(Theme.panel.inset.opacity(0.5), in: Rectangle())
        .overlay(alignment: .top) { Divider() }
        .background {
            PanelPrompt(isPresented: $enteringTime, title: "Time", initialValue: clock, action: "Set",
                        keyboard: .numbersAndPunctuation, isValid: {
                (PlaybackSettings.replayTime($0, duration: timeline.duration) ?? 0) > 0
            }) { text in
                if let value = PlaybackSettings.replayTime(text, duration: timeline.duration) { set(value) }
            }.frame(width: 0, height: 0)
        }
    }
}

private struct ReplayTimeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.3)
            .frame(width: 80, height: 30)
            .background(Theme.panel.field, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }
}
