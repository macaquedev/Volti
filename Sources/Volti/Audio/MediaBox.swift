import SwiftUI

struct MediaBox: View {
    let reader: ReaderModel
    let scoreID: Int64
    let name: String
    @Environment(ShellModel.self) private var shell
    @State private var player: LinkedTrack?
    @State private var collapsed = false
    @State private var loadError: String?

    var body: some View {
        Group {
            if let player {
                VStack(spacing: 4) {
                    Capsule().fill(.secondary).frame(width: 48, height: 5)
                        .frame(width: 100, height: 24).contentShape(Rectangle())
                        .onTapGesture { collapsed.toggle() }
                        .gesture(DragGesture(minimumDistance: 8).onEnded { collapsed = $0.translation.height > 0 })
                        .accessibilityLabel(collapsed ? "Expand audio" : "Collapse audio")
                        .accessibilityAction { collapsed.toggle() }
                    if !collapsed {
                        Text(AudioLibrary.displayName(for: name)).font(.subheadline).lineLimit(1)
                        PlaybackControls(player: player)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, collapsed ? 0 : 10)
                .frame(maxWidth: collapsed ? 104 : 520)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
                .onChange(of: player.playing && player.settings.locked, initial: true) {
                    shell.audioFlipLocked = player.playing && player.settings.locked
                }
                .onChange(of: reader.physicalPage) {
                    if player.playing && player.recordingTurns {
                        player.settings.record(page: reader.physicalPage, at: player.time)
                    }
                }
                .task(id: player.playing) {
                    while player.playing && !Task.isCancelled {
                        if let page = player.tick(), page < reader.physicalPageCount { reader.show(physicalPage: page) }
                        try? await Task.sleep(for: .milliseconds(40))
                    }
                }
            } else if let loadError {
                Text(loadError).font(.footnote).padding().background(.regularMaterial, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            do { player = try LinkedTrack(scoreID: scoreID, name: name) }
            catch { loadError = error.localizedDescription }
        }
        .onDisappear {
            player?.pause()
            shell.audioFlipLocked = false
        }
    }
}

private struct PlaybackControls: View {
    @Bindable var player: LinkedTrack
    @State private var editing = false
    @State private var scrub: Double?
    @State private var resume = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(clock(scrub ?? player.time))
                Slider(value: Binding(get: { scrub ?? player.time }, set: { scrub = $0 }), in: 0...player.duration) { active in
                    if active {
                        resume = player.playing
                        player.pause()
                    } else {
                        player.seek(scrub ?? player.time)
                        scrub = nil
                        if resume { player.play() }
                    }
                }
                .overlay {
                    GeometryReader { geo in
                        ForEach(player.settings.marks) { mark in
                            Rectangle().fill(Color.accentColor).frame(width: 2, height: 10)
                                .position(x: 14 + (geo.size.width - 28) * mark.time / player.duration, y: 3)
                        }
                    }.allowsHitTesting(false)
                }
                Text(clock(player.duration))
            }
            .font(.caption.monospacedDigit())
            HStack(spacing: 10) {
                Button(player.playing ? "Pause" : "Play", systemImage: player.playing ? "pause.fill" : "play.fill") {
                    if player.playing { player.pause() } else { player.play() }
                }
                Toggle("Lock Score", systemImage: player.settings.locked ? "lock.fill" : "lock.open", isOn: $player.settings.locked)
                Toggle("Record Page Turns", systemImage: "doc.badge.clock", isOn: $player.recordingTurns)
                Toggle("Loop", systemImage: "repeat", isOn: $player.settings.loopEnabled)
                Button("Playback Settings", systemImage: "ellipsis.circle") { editing = true }
                    .popover(isPresented: $editing) { settings }
            }
            .toggleStyle(.button).buttonStyle(.borderless).labelStyle(.iconOnly)
            .font(.title3).controlSize(.large)
            if let error = player.error { Text(error).font(.footnote) }
        }
    }

    private var settings: some View {
        Form {
            Section("Playback") {
                Text("Speed  \(Int((player.settings.speed * 100).rounded()))%")
                Slider(value: $player.settings.speed, in: 0.25...2, step: 0.05)
                Stepper("Pitch  \(player.settings.semitones) semitones", value: $player.settings.semitones, in: -12...12)
            }
            if player.settings.loopEnabled { loop }
            Section("Page Turns") {
                ForEach($player.settings.marks) { $mark in
                    Stepper("Page \(mark.page + 1)  ·  \(clock(mark.time))", value: $mark.time, in: 0...player.duration, step: 0.1)
                }
                .onDelete { player.settings.marks.remove(atOffsets: $0) }
                if player.settings.marks.isEmpty {
                    Text("Enable Record Page Turns and turn pages during playback. Play again to replay those turns.")
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .frame(width: 370, height: 470)
        .onDisappear { player.settings.marks.sort { $0.time < $1.time } }
    }

    @ViewBuilder private var loop: some View {
        if player.duration > 0.1 {
            let start = Binding(get: { player.range.lowerBound }, set: { player.settings.loopStart = $0 })
            let end = Binding(get: { player.range.upperBound }, set: { player.settings.loopEnd = $0 })
            Section("Loop") {
                Stepper("Start  \(clock(start.wrappedValue))", value: start, in: 0...max(0, end.wrappedValue - 0.1), step: 0.1)
                Slider(value: start, in: 0...max(0, end.wrappedValue - 0.1))
                Stepper("End  \(clock(end.wrappedValue))", value: end, in: min(player.duration, start.wrappedValue + 0.1)...player.duration, step: 0.1)
                Slider(value: end, in: min(player.duration, start.wrappedValue + 0.1)...player.duration)
            }
        }
    }

    private func clock(_ time: Double) -> String {
        String(format: "%d:%04.1f", Int(time / 60), time.truncatingRemainder(dividingBy: 60))
    }
}
