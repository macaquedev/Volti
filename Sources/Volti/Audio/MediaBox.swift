import SwiftUI

/// Keep the player mounted even when the reader hides all of its controls.
struct MediaBox: View {
    let reader: ReaderModel
    let scoreID: Int64
    let tracks: [ScoreTrack]
    let showsControls: Bool
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKeys.playbackControls) private var alwaysShow = false
    @AppStorage(SettingsKeys.flipScope) private var flipScope = FlipScope.setlists
    @AppStorage(SettingsKeys.systemAudio) private var systemAudio = false
    @State private var selected: ScoreTrack?
    @State private var player: LinkedTrack?
    @State private var artist: String?
    @State private var loadError: String?
    @State private var collapsed = false
    @State private var precision = false
    @State private var compact = false

    private struct Source: Hashable {
        let scoreID: Int64
        let track: ScoreTrack?
        let systemAudio: Bool
    }

    private var index: Int { selected.flatMap(tracks.firstIndex(of:)) ?? 0 }
    private var source: Source {
        let track = tracks.isEmpty ? nil : tracks[index]
        return Source(scoreID: scoreID, track: track, systemAudio: systemAudio)
    }

    private var selection: Binding<Int> {
        Binding(get: { index }, set: { if tracks.indices.contains($0) { selected = tracks[$0] } })
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if !shell.panels.isPresented, !shell.showsDisplayOptions, !settings.performanceMode,
               reader.annotations?.isEditing != true, player?.recordingTurns != true {
                if showsControls, let track = source.track {
                    panel(track)
                } else if alwaysShow, let player {
                    transport(player)
                        .foregroundStyle(.black.opacity(0.2))
                        .padding(.trailing, 17)
                        .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onGeometryChange(for: Bool.self) { $0.size.width < 620 } action: { compact = $0 }
        .task(id: source) { [source] in await load(source) }
        .task(id: player?.playing) {
            guard let player else { return }
            while !Task.isCancelled, player.playing, shell.linkedTrack === player {
                if let page = player.tick(), (0..<reader.physicalPageCount).contains(page) {
                    reader.show(physicalPage: page)
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        .onChange(of: reader.physicalPage) {
            if let player, player.playing, player.recordingTurns, player.time > 0 {
                player.settings.record(page: reader.physicalPage, at: player.time)
            }
        }
        .onChange(of: player?.recordingTurns) { previous, recording in
            if previous == true && recording == false { shell.controlsVisible = true }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active, let player, player.recordingTurns {
                player.pause()
                player.recordingTurns = false
            }
        }
        .onDisappear { releasePlayer() }
    }

    private func load(_ source: Source) async {
        guard !Task.isCancelled else { return }
        releasePlayer()
        precision = false
        artist = nil
        loadError = nil
        selected = source.track
        guard let track = source.track else { return }
        do {
            let linked = try LinkedTrack(scoreID: source.scoreID, track: track)
            player = linked
            shell.linkedTrack = linked
            if case .music = track { artist = linked.musicArtist }
            else {
                let info = await track.metadata()
                guard !Task.isCancelled, player === linked else { return }
                artist = info?.artist
            }
        } catch { loadError = error.localizedDescription }
    }

    private func releasePlayer() {
        guard let player else { return }
        player.pause()
        player.recordingTurns = false
        if shell.linkedTrack === player { shell.linkedTrack = nil }
        self.player = nil
    }

    private func panel(_ track: ScoreTrack) -> some View {
        ZStack(alignment: .top) {
            if precision, let player {
                TrackLoopPrecision(player: player, precision: $precision)
                    .frame(height: 152)
            } else {
                if !collapsed { content(track).padding(.top, 17) }
                grip
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: collapsed ? 12 : compact && !precision ? 244 : 146.5, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background {
            // Continue the backing behind the sibling seek strip and home indicator.
            Color(white: precision ? 0.16 : 0.294)
                .padding(.bottom, -128)
                .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.2), value: collapsed)
    }

    private var grip: some View {
        Button { collapsed.toggle() } label: {
            Capsule().fill(.white).frame(width: 44, height: 6)
                .frame(width: 100, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .highPriorityGesture(DragGesture(minimumDistance: 8).onEnded { value in
            if abs(value.translation.height) > 8 { collapsed = value.translation.height > 0 }
        })
        .accessibilityLabel(collapsed ? "Expand audio" : "Collapse audio")
        .accessibilityIdentifier("audio.grip")
    }

    @ViewBuilder private func content(_ track: ScoreTrack) -> some View {
        let artwork = TrackArtwork(tracks: tracks, selection: selection)
        if compact {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    artwork.frame(width: 120, height: 90)
                    details(track)
                }
                if let player {
                    controls(player)
                    timeline(player)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 1) {
                artwork.frame(width: 184, height: 138)
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        details(track)
                        if let player { controls(player).frame(width: 337) }
                    }
                    .frame(height: 84, alignment: .top)
                    if let player { timeline(player) }
                }
            }
        }
    }

    private func details(_ track: ScoreTrack) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(player?.musicTitle ?? track.displayName).font(.system(size: 15, weight: .semibold))
            if let artist { Text(artist) }
            if let error = loadError ?? player?.error {
                Text(error).lineLimit(2)
            } else if let player {
                TrackClock(player: player)
            }
        }
        .font(.system(size: 14))
        .lineLimit(1)
        .padding(.top, 8)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timeline(_ player: LinkedTrack) -> some View {
        TrackLoop(player: player, precision: $precision)
            .frame(height: 44)
            .id(ObjectIdentifier(player))
    }

    private func controls(_ player: LinkedTrack) -> some View {
        let loop = player.settings.loopEnabled
        let canLock = settings.flipBetweenScores && reader.queue.entries.count > 1
            && (flipScope == .always || (flipScope == .setlists && reader.queue.currentSetlistItemID != nil))
        let rule = Rectangle().fill(.white.opacity(0.5)).frame(width: 0.5)
        return HStack(spacing: 0) {
            rule
            VStack(spacing: 8) {
                HStack(spacing: 9) {
                    TrackAdjustment(player: player)
                    Button { player.settings.locked.toggle() } label: {
                        Image(systemName: "lock.fill").font(.system(size: 18))
                    }
                    .buttonStyle(TrackButtonStyle(selected: player.settings.locked))
                    .disabled(!canLock)
                    .accessibilityLabel("Lock Score")
                    .accessibilityAddTraits(player.settings.locked ? .isSelected : [])
                }
                HStack(spacing: 9) {
                    ReplayControls(player: player, reader: reader)
                    TrackLoopButton(player: player)
                }
            }
            .padding(.horizontal, compact ? 8 : 16.5)
            rule
            VStack(spacing: 0) {
                TrackVolumeView().frame(height: loop ? 28 : 38).offset(y: -7)
                transport(player)
            }
            .frame(maxWidth: 156)
            .padding(.horizontal, compact ? 6 : 17)
        }
        .frame(height: loop ? 72 : 84)
        .id(ObjectIdentifier(player))
    }

    private func transport(_ player: LinkedTrack) -> some View {
        HStack(spacing: 0) {
            transportButton("Rewind", "backward.fill", 19) { player.seek(0) }
            transportButton("Play", "play.fill", 33) {
                player.play()
                if player.playing && player.settings.replayEnabled && !player.settings.marks.isEmpty {
                    shell.controlsVisible = false
                }
            }
            transportButton("Pause", "pause.fill", 25) { player.pause() }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 156, maxHeight: 44)
    }

    private func transportButton(_ title: LocalizedStringKey, _ symbol: String, _ size: CGFloat,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

struct TrackButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: 52)
            .frame(minHeight: 32, maxHeight: 38)
            .background(selected ? Color.black : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.2)
    }
}

private struct TrackClock: View {
    let player: LinkedTrack

    var body: some View {
        let clock = PlaybackSettings.clock
        let times = "\(clock(player.time, false)) / \(clock(player.duration, false))"
        let loop = player.settings
        let handles = loop.loopHandles(duration: player.duration)
        let bounds = loop.loopEnabled ? " (\(clock(handles.lowerBound, false))-\(clock(handles.upperBound, false)))" : ""
        Text(times + bounds).monospacedDigit().minimumScaleFactor(0.65)
    }
}
