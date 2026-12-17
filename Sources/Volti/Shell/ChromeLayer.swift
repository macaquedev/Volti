import SwiftUI

extension AppModel {
    func showsTabs(showSingleTab: Bool) -> Bool {
        !isSecondaryWindow && tabs.placeholderTitle == nil && !tabs.isEmpty && (showSingleTab || tabs.tabs.count > 1)
    }
}

struct ChromeLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryModel.self) private var library
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings

    @AppStorage("setting.showSingleTab") private var showSingleTab = false

    private var editingAnnotations: AnnotationModel? {
        guard let annotations = tabs.active?.annotations, annotations.isEditing else { return nil }
        return annotations
    }

    private var showsReadingChrome: Bool {
        guard !shell.showsDisplayOptions, editingAnnotations == nil else { return false }
        if tabs.isEmpty { return app.didRestoreLastScore || shell.controlsVisible }
        return shell.controlsVisible && !settings.performanceMode
    }

    private var showsSeekBar: Bool {
        guard tabs.placeholderTitle == nil else { return false }
        return showsReadingChrome || ((settings.keepSeekBarVisible || shell.linkedTrack?.recordingTurns == true) && !settings.performanceMode
            && !shell.showsDisplayOptions && editingAnnotations == nil)
    }

    private struct UpNext: Equatable {
        enum Source: Equatable {
            case reader(ReaderModel.ID)
            case placeholder(Int64)
        }

        let source: Source
        let title: String
    }

    @State private var visibleNotice: UpNext?

    private var upNext: UpNext? {
        guard !shell.showsDisplayOptions, editingAnnotations == nil, settings.upNext,
              settings.flipBetweenScores, !shell.audioFlipLocked else { return nil }
        let source: UpNext.Source
        if let placeholder = tabs.placeholder {
            source = .placeholder(placeholder.currentSetlistItemID)
        } else {
            guard let model = tabs.active, model.pageCount > 0,
                  model.currentPage + model.visiblePageCount >= model.pageCount else { return nil }
            source = .reader(model.id)
        }
        return tabs.upNextTitle.map { UpNext(source: source, title: $0) }
    }

    private var showsUtilityPanel: Bool { showsReadingChrome && shell.menu == .audio }

    private var state: ChromeState {
        ChromeState(reading: showsReadingChrome, annotating: editingAnnotations != nil, utilityPanel: showsUtilityPanel, hasScore: !tabs.isEmpty)
    }

    @State private var shownState = ChromeState()

    var body: some View {
        ZStack(alignment: .topTrailing) {
            MetronomeBeatFlash()
            if showsUtilityPanel {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .onTapGesture {
                        shell.dismissMenu()
                        if !tabs.isEmpty { shell.controlsVisible = false }
                    }
                    .accessibilityIdentifier("menu.metronome.dismiss")
            }
            VStack(spacing: 8) {
                if showsReadingChrome {
                    TitleBar().transition(.move(edge: .top))
                    if app.showsTabs(showSingleTab: showSingleTab) {
                        TabBar().frame(height: 60).padding(.top, 2).transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
                    .overlay(alignment: .top) {
                        if let reader = tabs.active, tabs.placeholderTitle == nil {
                            ScoreNoteReminder(reader: reader)
                                .id(reader.id)
                                .padding(.top, showsReadingChrome ? 12 : 10)
                        }
                    }
                if let reader = tabs.active, tabs.placeholderTitle == nil, let id = reader.score.id,
                   let tracks = library.score(id: id)?.audioTracks, !tracks.isEmpty {
                    MediaBox(reader: reader, scoreID: id, tracks: tracks, showsControls: showsReadingChrome)
                        .id(reader.id)
                }
                if let model = tabs.active, showsSeekBar {
                    SeekBar(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if let annotations = editingAnnotations, let reader = tabs.active {
                VStack(spacing: 0) {
                    if annotations.barAtBottom { Spacer(minLength: 0).allowsHitTesting(false) }
                    AnnotationToolbar(reader: reader, annotations: annotations)
                    if !annotations.barAtBottom { Spacer(minLength: 0).allowsHitTesting(false) }
                }
                .transition(.opacity)
            }
            // Paper and both toolbars share the tint. Floating panels appear above it.
            if settings.sepia, tabs.active?.renderer != nil {
                Theme.reader.sepia
                    .ignoresSafeArea(.container)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let player = shell.linkedTrack, player.recordingTurns {
                ReplayStopButton(player: player)
                    .padding(.trailing, 1)
            }
            if let reader = tabs.active, let notice = reader.pageNotice {
                let isFlag = if case .flag = notice.content { true } else { false }
                PageIndicator(content: notice.content)
                    .padding(.top, isFlag && !showsReadingChrome ? 16 : 70).padding(.trailing, 16)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                    .task(id: notice.id) {
                        do { try await Task.sleep(for: .milliseconds(isFlag ? 1120 : 800)) } catch { return }
                        guard reader.pageNotice?.id == notice.id else { return }
                        withAnimation(isFlag ? .easeInOut(duration: 0.5) : .easeOut(duration: 0.2)) {
                            reader.pageNotice = nil
                        }
                    }
                    .onDisappear {
                        if reader.pageNotice?.id == notice.id { reader.pageNotice = nil }
                    }
            }
            if let notice = visibleNotice, notice == upNext {
                Text("Up next: \(notice.title)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 12.5)
                    .frame(height: 29.5)
                    .background(Color.black.opacity(0.61), in: Capsule())
                    .shadow(color: .black.opacity(0.21), radius: 14, y: 6)
                    .padding(.top, TitleBarMetrics.topInset).padding(.trailing, 10)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("toast.upNext")
            }
            if let annotations = editingAnnotations, let reader = tabs.active {
                if annotations.showsToolPanel, let preset = annotations.selectedPreset {
                    FloatingAnnotationPanel(annotations: annotations, preset: preset)
                        .id(preset.id)
                        .transition(.opacity)
                }
                if annotations.showsLayers {
                    LayersPanel(reader: reader, annotations: annotations)
                        .transition(.opacity)
                }
                if annotations.hiddenLayerWarning {
                    Text("The current layer is hidden.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 7)
                        .background(Color.black.opacity(0.6), in: Capsule())
                        .padding(.trailing, 10)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("annotation.hiddenLayerWarning")
                        .task {
                            try? await Task.sleep(for: .seconds(1.5))
                            if !Task.isCancelled { annotations.hiddenLayerWarning = false }
                        }
                }
                if annotations.showsDiscardPrompt {
                    AnnotationDiscardPrompt(annotations: annotations)
                        .transition(.opacity)
                }
            }
            if showsUtilityPanel {
                MetronomePanel()
                    .padding(.top, TitleBarMetrics.topInset + TitleBarMetrics.height + 8)
                    .padding(.trailing, TitleBarMetrics.edgeInset)
                    .transition(.opacity)
            }
        }
        .animation(shownState.animation(to: state), value: state)
        .onChange(of: state) { _, new in shownState = new }
        .onAppear { shownState = state }
        .task(id: upNext) {
            let next = upNext
            withAnimation(Motion.chrome) { visibleNotice = next }
            guard let next else { return }
            try? await Task.sleep(for: .seconds(4.2))
            guard !Task.isCancelled, next == visibleNotice else { return }
            withAnimation(Motion.chrome) { visibleNotice = nil }
        }
    }
}

/// Sits above the chrome dimmer so the indicator is equally legible with controls open or closed.
private struct PageIndicator: View {
    let content: ReaderModel.PageNotice.Content

    var body: some View {
        Circle()
            .fill(Color(white: 0.9375))
            .frame(width: 54, height: 54)
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .overlay {
                Group {
                    switch content {
                    case .turns(let split):
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .circular).strokeBorder(lineWidth: 2)
                            if split { Rectangle().frame(height: 2) }
                        }
                        .frame(width: 21, height: 27)
                    case .flag(let flagged):
                        Image(systemName: flagged ? "flag.fill" : "flag")
                            .font(.system(size: 20, weight: .medium))
                    }
                }
                .foregroundStyle(Color(.displayP3, red: 0.273, green: 0.609, blue: 0.777))
            }
    }
}

private struct ChromeState: Equatable {
    var reading = true
    var annotating = false
    var utilityPanel = false
    var hasScore = false

    func animation(to new: ChromeState) -> Animation? {
        // The first score opens during launch, when an animated removal can stall and strand the title bar.
        if !hasScore, new.hasScore { return nil }
        if annotating != new.annotating { return new.annotating ? Motion.annotateEnter : Motion.annotateExit }
        if utilityPanel != new.utilityPanel { return new.utilityPanel ? Motion.utilityPanelOpen : Motion.utilityPanelClose }
        return Motion.chrome
    }
}

private struct MetronomeBeatFlash: View {
    @Environment(AudioToolsModel.self) private var audio
    @AppStorage(MetronomePreferences.size) private var size = 0
    @AppStorage(MetronomePreferences.tint) private var tint = RGBA.black.hex
    @AppStorage(MetronomePreferences.tick) private var tick = ""
    @AppStorage(MetronomePreferences.tock) private var tock = ""

    private struct Border: Shape {
        let width: CGFloat

        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            let radius = 18 - width
            path.addRoundedRect(in: rect.insetBy(dx: width, dy: width),
                                cornerSize: CGSize(width: radius, height: radius), style: .continuous)
            return path
        }
    }

    var body: some View {
        let peak = audio.showsVisualBeat ? 0.9 : 0.0
        let tempo = audio.playbackTempo
        Border(width: MetronomePreferences.borderWidth(size: size))
            .fill(RGBA(hex: tint).color, style: FillStyle(eoFill: true))
            .ignoresSafeArea()
            .keyframeAnimator(initialValue: 0.0, trigger: audio.beatPulse) { border, opacity in
                border.opacity(opacity)
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(peak)
                    Motion.beatFlash(tempo: tempo)
                }
            }
            .allowsHitTesting(false)
            .task(id: [tick, tock]) {
                let sounds = await MetronomeSounds.load(tick: tick, tock: tock)
                guard !Task.isCancelled else { return }
                audio.setMetronomeSounds(sounds)
            }
    }
}
