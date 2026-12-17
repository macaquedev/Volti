import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @Environment(UsageTracker.self) private var usage
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.colorScheme) private var windowScheme
    @State private var systemScheme: ColorScheme?
    @AppStorage(SettingsKeys.bestFitControls) private var bestFitControls = false

    @AppStorage(SettingsKeys.splitView) private var splitView = true
    @AppStorage(SettingsKeys.fullscreenMenus) private var fullscreenMenus = false
    @AppStorage(PianoLayout.heightKey) private var pianoHeight = PianoLayout.defaultHeight

    private var bottomInset: CGFloat {
        guard case .tool(.piano) = shell.panels.panel else { return 0 }
        return PianoLayout.dockedHeight(pianoHeight)
    }

    private func presentation(_ menu: ToolbarMenu?) -> MenuPresentation {
        .style(for: menu, splitView: splitView, fullscreenMenus: fullscreenMenus, secondary: app.isSecondaryWindow)
    }

    private var statusMenu: ToolbarMenu? {
        let menu = shell.menus.statusSurface(annotating: tabs.editingAnnotations != nil,
                                            tiledLayers: tabs.tiledAnnotations != nil && tabs.tiledPreset == nil)
        return presentation(menu) == .floating ? nil : menu
    }

    /// Read the appearance only when the window has no override. The reader
    /// can then request black status icons without changing System menus.
    private var windowPreference: ColorScheme? {
        if settings.interfaceStyle == .system, systemScheme == nil { return nil }
        return Theme.statusBarScheme(
            panelScheme: settings.interfaceStyle.colorScheme,
            menu: statusMenu,
            panel: shell.panels.panel, sharing: shell.panels.sharing != nil,
            displayOptions: shell.showsDisplayOptions, annotations: tabs.active?.annotations,
            systemScheme: systemScheme)
    }

    private var interfaceScheme: ColorScheme {
        settings.interfaceStyle.colorScheme ?? (windowPreference == nil ? windowScheme : systemScheme ?? windowScheme)
    }

    private var layers: some View {
        ZStack {
            Theme.reader.backdrop.ignoresSafeArea()
            ReaderStage().paperGradient().modifier(DockedSidebarInset(bottomInset: bottomInset))
                .dropDestination(for: ScoreTransfer.self) { items, _ in
                    guard let score = items.first?.resolve(in: app) else { return false }
                    app.open(score)
                    return true
                }
                .ignoresSafeArea(.keyboard)
            GeometryReader { proxy in
                Rectangle().fill(Theme.reader.chromeDim).blendMode(.multiply)
                    .opacity(dimPaper(in: proxy) ? 1 : 0)
                    .ignoresSafeArea()
            }
            .allowsHitTesting(false)
            ChromeLayer().chromeSurface()
                .padding(.leading, shell.dockedWidth)
                .padding(.bottom, bottomInset)
                .ignoresSafeArea(.container, edges: bottomInset > 0 ? .bottom : [])
                .animation(.easeInOut(duration: 0.25), value: bottomInset)
                .animation(Motion.sidebar(opening: shell.dockedWidth > 0), value: shell.dockedWidth)
                .ignoresSafeArea(.keyboard)
            // Place this above the annotation toolbar, which extends behind the
            // right-hand status icons when a dark Layers panel is tiled.
            GeometryReader { proxy in
                if settings.showStatusBar, Theme.needsStatusBackdrop(
                    scheme: interfaceScheme, menu: statusMenu,
                    docked: shell.dockedWidth > 0, dimmed: dimPaper(in: proxy), panel: shell.panels.panel,
                    sharing: shell.panels.sharing != nil, displayOptions: shell.showsDisplayOptions
                ) {
                    Theme.panel.scrim
                        .frame(height: proxy.safeAreaInsets.top)
                        .offset(y: -proxy.safeAreaInsets.top)
                }
            }
            .allowsHitTesting(false)
            if settings.performanceMode, !tabs.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            settings.performanceMode = false
                            shell.controlsVisible = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .resizable()
                                .frame(width: 22.5, height: 22.5)
                                .foregroundStyle(Theme.accent.onPaper)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Exit Performance Mode")
                        .accessibilityIdentifier("performance.exit")
                    }
                    Spacer()
                }
            }
            MenuOverlay(presentation: presentation)
            if let annotations = tabs.editingAnnotations, annotations.showsDiscardPrompt {
                AnnotationDiscardPrompt(annotations: annotations)
                    .ignoresSafeArea(.keyboard)
                    .transition(.opacity)
            }
            if shell.showsScoreOptions, let model = tabs.active {
                TitleMenu(model: model, mode: .overlay).chromeSurface()
            }
            ZStack {
                if shell.showsDisplayOptions { DisplayOptionsOverlay() }
            }
            .animation(Motion.displayOptions(opening: shell.showsDisplayOptions), value: shell.showsDisplayOptions)
        }
        .themedRoot(interfaceScheme, statusBarScheme: windowPreference)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shell.panels.windowWidth = $0 }
        .onChange(of: windowPreference == nil ? windowScheme : nil, initial: true) { _, observed in
            if let observed { systemScheme = observed }
        }
        .persistentSystemOverlays(.hidden)
    }

    private func dimPaper(in proxy: GeometryProxy) -> Bool {
        guard shell.controlsVisible, !settings.performanceMode, tabs.editingAnnotations == nil else { return false }
        let viewport = CGSize(width: proxy.size.width - shell.dockedWidth,
                              height: proxy.size.height + proxy.safeAreaInsets.bottom)
        return !ViewingOptions.fitsBelowControls(bestFit: bestFitControls,
                                                halfPageTurns: settings.halfPageTurns, in: viewport)
    }

    private var observedLayers: some View {
        layers
        .modifier(MIDIRouting())
        .onChange(of: splitView, initial: true) {
            shell.panels.allowsDock = !app.isSecondaryWindow && splitView
        }
        .onChange(of: presentation(shell.menu), initial: true) { _, style in
            if style == .floating { shell.controlsVisible = true }
        }
        .onChange(of: app.services.initialScanComplete && library.hasLoaded, initial: true) {
            app.restoreLastScoreIfNeeded()
        }
        .onChange(of: library.membership.activeID) {
            guard !app.restoringLibrary else { return }
            shell.scoresMenu.path = NavigationPath()
            shell.setlistsMenu.restore(from: library.setlists)
            shell.setlistsMenu.clipboard = []
            shell.setlistsMenu.copiedSetlist = nil
            tabs.libraryDidChange()
        }
        .onChange(of: library.setlistItems) {
            if !app.restoringLibrary { tabs.libraryDidChange() }
        }
        .onChange(of: shell.panels.panel?.isPageEditor == true) { _, editing in
            // Changes during a page edit must not redirect its draft to the next tab.
            if !editing && !app.restoringLibrary { tabs.resumeLibraryChanges() }
        }
        .onChange(of: library.scoresByID) {
            guard !app.restoringLibrary else { return }
            for model in tabs.tabs {
                guard let latest = tabs.currentEntry(model.score), latest.sha256 == model.documentHash else {
                    tabs.close(model.id)
                    continue
                }
                guard latest != model.score else { continue }
                if app.services.windows.focused === app, model === tabs.active {
                    if latest.tempo != model.score.tempo, latest.tempo != Int(app.audio.tempo.rounded()) {
                        app.audio.useScore(latest)
                    } else if latest.pitchSetting != model.score.pitchSetting {
                        app.audio.restorePitch(for: latest)
                    }
                }
                model.updateMetadata(latest)
            }
        }
        .onChange(of: library.flags) {
            guard !app.restoringLibrary else { return }
            for model in tabs.tabs {
                model.updateFlags(Set(library.flags(for: model.score.documentID).map(\.page)))
            }
        }
        .onChange(of: tabs.active?.annotations?.isEditing ?? false) { wasEditing, isEditing in
            if wasEditing && !isEditing { withAnimation(Motion.chrome) { shell.controlsVisible = false } }
        }
    }

    private var reader: some View {
        observedLayers
        .onChange(of: app.blocksExternalNavigation) { app.resumePendingLink() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // A system appearance change can happen while this window is
            // covered and still using a local reader or Settings override.
            if phase == .active, let style = app.window?.screen.traitCollection.userInterfaceStyle,
               style != .unspecified {
                systemScheme = style == .dark ? .dark : .light
            }
            app.phaseChanged(phase)
        }
        .onChange(of: tabs.activeID) { refreshReaderState() }
        .onChange(of: tabs.placeholder?.currentSetlistItemID) { refreshReaderState() }
        .onChange(of: tabs.active?.relativePage) { refreshReaderState() }
        .onChange(of: usage.hasConsent) { refreshReaderState() }
        .onChange(of: app.restoringLibrary) { refreshReaderState() }
        .onChange(of: settings.keepAwake) { refreshReaderState() }
        .onChange(of: shell.menu) { _, menu in if menu == nil { tabs.active?.reclaimKeyboardFocus() } }
        .onChange(of: tabs.tiledAnnotations != nil) { _, editing in
            if editing { tabs.active?.reclaimKeyboardFocus() }
        }
        .onChange(of: shell.readerRequest) { _, request in
            guard let request else { return }
            shell.readerRequest = nil
            switch request {
            case .annotate: tabs.active?.beginAnnotating()
            case .metronome: shell.menu = .audio
            }
        }
    }

    var body: some View {
        @Bindable var shell = shell
        reader
        .disabled(app.restoringLibrary)
        .onOpenURL { url in app.open(externalURL: url) }
        .scoreFileImporter(isPresented: $shell.showingImporter, app: app)
        .background { ImportPrompts(session: app.scoreImport).environment(\.colorScheme, interfaceScheme) }
        .dropDestination(for: URL.self) { urls, _ in
            guard ExternalDragDrop.isEnabled else { return false }
            return app.scoreImport.receive(urls, in: app, source: .drop)
        }
        .sheet(item: $shell.sheet, onDismiss: { tabs.active?.reclaimKeyboardFocus() }) { sheet in
            ShellSheetContent(sheet: sheet)
                .panelPresentation()
                .environment(\.panelScheme, interfaceScheme)
        }
        .alert("Error", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
    }

    private func refreshReaderState() {
        if app.services.windows.focused === app { app.services.refreshReaderState() }
    }
}

private struct ShellSheetContent: View {
    let sheet: ShellSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch sheet {
        case .nowPlaying:
            NowPlayingSheet()
        case .placeholder(let name):
            NavigationStack {
                FeaturePlaceholderView(title: name, symbol: "hammer", message: "\(name) is not available yet.")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        }
    }
}

private struct ReaderStage: View {
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @Environment(ViewingSettings.self) private var settings

    var body: some View {
        // Observe the toolbar even during startup. Restoring the first page
        // and hiding the toolbar can happen in separate transactions.
        let clearance = shell.controlsVisible && !settings.performanceMode
        if let title = tabs.placeholderTitle {
            PlaceholderPage(title: title, options: settings.options, reservesTitleBar: clearance)
        } else if let model = tabs.active {
            ReaderContent(
                model: model, options: settings.options, dimsPages: settings.pageDimming,
                reservesTitleBar: clearance)
                .id(model.id)
                .ignoresSafeArea()
        } else {
            EmptyReaderView()
        }
    }
}

/// What forScore shows for a setlist placeholder: a blank white page carrying only its name.
private struct PlaceholderPage: View {
    let title: String
    let options: ViewingOptions
    let reservesTitleBar: Bool
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @Environment(ShellModel.self) private var shell
    @Environment(\.scenePhase) private var phase
    @AppStorage(SettingsKeys.gestureTap) private var tapEnabled = true
    @AppStorage(SettingsKeys.gestureSwipe) private var swipeEnabled = true

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            let clearance = reservesTitleBar ? TitleBarMetrics.readerClearance : 0
            Theme.page.paper.ignoresSafeArea()
            Text(verbatim: title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.black)
                .position(x: proxy.size.width / 2, y: height * 0.276 - proxy.safeAreaInsets.top)
                .contentShape(Rectangle())
                .onTapGesture { point in tap(at: point.x / max(1, proxy.size.width)) }
                .gesture(DragGesture().onEnded { swipe($0.translation) })
                // Keep inert title controls outside the page's gesture surface.
                .padding(.top, clearance)
        }
        .background(keyboard)
        .accessibilityIdentifier("reader.placeholder")
    }

    private var keyboard: some View {
        let shortcuts = ShortcutStore.shared
        let mode = app.readerKeyMode
        let commands = shortcuts.allBindings.filter { binding in
            guard let action = shortcuts.action(for: binding) else { return false }
            return mode.accepts(action) && action.isAvailable
        }
        return KeyCaptureView(isActive: phase == .active && !commands.isEmpty, commands: commands) { binding in
            guard tabs.placeholderTitle != nil, let action = shortcuts.action(for: binding),
                  app.readerKeyMode.accepts(action) else { return }
            app.performShortcut(action)
        }
        .frame(width: 0, height: 0)
    }

    private func tap(at fraction: CGFloat) {
        switch options.tapZone(at: fraction, tapEnabled: tapEnabled) {
        case .centre: shell.toggleControls()
        case .left: turn(.previous)
        case .right: turn(.next)
        }
    }

    private func swipe(_ delta: CGSize) {
        guard swipeEnabled, abs(delta.width) > abs(delta.height) else { return }
        turn(options.horizontalTurn(delta.width < 0 ? .next : .previous))
    }

    private func turn(_ direction: TurnDirection) {
        guard options.flipBetweenScores, !shell.audioFlipLocked else { return }
        tabs.turnPlaceholder(direction)
    }
}

private struct ReaderContent: View {
    @AppStorage(PDFAnnotationVisibility.key) private var pdfMask = PDFAnnotationVisibility.all.rawValue
    let model: ReaderModel
    let options: ViewingOptions
    let dimsPages: Bool
    let reservesTitleBar: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let renderer = model.renderer {
                ReaderRepresentable(model: model, renderer: renderer, options: options, reservesTitleBar: reservesTitleBar)
                    .onChange(of: model.annotations?.isEditing == true ? nil : pdfMask, initial: true) { _, mask in
                        // Rebuilding the canvas during an edit would lose its undo history.
                        if mask != nil, renderer.refreshPDFAnnotationVisibility() { model.onCropsChange() }
                    }
                    .brightness(dimsPages && colorScheme == .dark ? -0.12 : 0)
            } else if model.isLoading {
                ProgressView().tint(Theme.reader.text)
            } else {
                ContentUnavailableView("Cannot open this PDF", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.reader.text)
                    .environment(\.colorScheme, .light)
            }
        }
    }
}
