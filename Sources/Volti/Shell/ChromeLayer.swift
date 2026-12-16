import SwiftUI

struct ChromeLayer: View {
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
        if tabs.isEmpty { return true }
        return shell.controlsVisible && !settings.performanceMode
    }

    private var showsSeekBar: Bool {
        showsReadingChrome || (settings.keepSeekBarVisible && !settings.performanceMode
            && !shell.showsDisplayOptions && editingAnnotations == nil)
    }

    private var upNextTitle: String? {
        guard !shell.showsDisplayOptions, editingAnnotations == nil, settings.upNext,
              settings.flipBetweenScores, !shell.audioFlipLocked, let model = tabs.active,
              model.pageCount > 0, model.currentPage + model.visiblePageCount >= model.pageCount else { return nil }
        return model.nextInQueue?.title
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
                    .onTapGesture { shell.dismissMenu() }
                    .accessibilityIdentifier("menu.metronome.dismiss")
            }
            VStack(spacing: 8) {
                if showsReadingChrome {
                    TitleBar().transition(.move(edge: .top))
                    if tabs.tabs.count > 1 || (showSingleTab && !tabs.isEmpty) { TabBar().transition(.opacity) }
                }
                Spacer(minLength: 0).allowsHitTesting(false)
                if let reader = tabs.active, let id = reader.score.id, let name = library.score(id: id)?.audioFilename {
                    MediaBox(reader: reader, scoreID: id, name: name)
                        .id("\(id)-\(name)")
                        .opacity(showsReadingChrome ? 1 : 0)
                        .allowsHitTesting(showsReadingChrome)
                        .accessibilityHidden(!showsReadingChrome)
                }
                if let model = tabs.active, showsSeekBar {
                    SeekBar(model: model, upNextTitle: upNextTitle).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            if !showsSeekBar, let title = upNextTitle {
                Text("Up next: \(title)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(.top, -2).padding(.trailing, 11)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityIdentifier("toast.upNext")
            }
            if let annotations = editingAnnotations, let reader = tabs.active {
                VStack(spacing: 0) {
                    if annotations.barAtBottom { Spacer(minLength: 0).allowsHitTesting(false) }
                    AnnotationToolbar(reader: reader, annotations: annotations)
                    if !annotations.barAtBottom { Spacer(minLength: 0).allowsHitTesting(false) }
                }
                .transition(.opacity)
                if annotations.showsStampPanel, annotations.selectedPreset?.kind == .stamp {
                    StampPanel(annotations: annotations)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.leading, 10)
                        .padding(.top, 303)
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
                    .padding(.top, TitleBarMetrics.topInset + TitleBarMetrics.height)
                    .padding(.trailing, 10)
                    .transition(.opacity)
            }
        }
        .animation(shownState.animation(to: state), value: state)
        .onChange(of: state) { _, new in shownState = new }
        .onAppear { shownState = state }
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
    @State private var opacity = 0.0

    var body: some View {
        Rectangle()
            .strokeBorder(Theme.utility.accent, lineWidth: audio.lastBeatWasDownbeat ? 14 : 8)
            .ignoresSafeArea()
            .opacity(opacity)
            .allowsHitTesting(false)
            .onChange(of: audio.beatPulse) {
                guard audio.showsVisualBeat else { return }
                opacity = 0.85
                withAnimation(Motion.beatFlash) { opacity = 0 }
            }
    }
}
