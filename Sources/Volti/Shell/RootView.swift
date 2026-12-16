import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(ShellModel.self) private var shell
    @Environment(TabsModel.self) private var tabs
    @Environment(ViewingSettings.self) private var settings
    @Environment(FaceGestureEngine.self) private var faceEngine
    @Environment(LibraryModel.self) private var library
    @Environment(UsageTracker.self) private var usage
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var shell = shell
        ZStack {
            Theme.reader.backdrop.ignoresSafeArea()
            ReaderStage().modifier(DockedSidebarInset())
                .ignoresSafeArea(.keyboard)
            Rectangle()
                .fill(Theme.reader.chromeDim)
                .blendMode(.multiply)
                .ignoresSafeArea()
                .opacity(shell.controlsVisible && !settings.performanceMode && !(tabs.active?.annotations?.isEditing ?? false) ? 1 : 0)
                .allowsHitTesting(false)
            ChromeLayer().chromeSurface()
                .ignoresSafeArea(.keyboard)
            MenuOverlay()
            if shell.showsScoreOptions, let model = tabs.active {
                TitleMenu(model: model, mode: .overlay).chromeSurface()
            }
            ZStack {
                if shell.showsDisplayOptions { DisplayOptionsOverlay() }
            }
            .animation(Motion.displayOptions(opening: shell.showsDisplayOptions), value: shell.showsDisplayOptions)
        }
        .themedRoot(settings.interfaceStyle)
        .statusBarHidden(!settings.showStatusBar)
        .persistentSystemOverlays(.hidden)
        .task { await app.observeLibrary() }
        .task { await app.rescan() }
        .onAppear { app.restoreLastScoreIfNeeded() }
        .onChange(of: library.hasLoaded) { app.restoreLastScoreIfNeeded() }
        .onChange(of: tabs.active?.annotations?.isEditing ?? false) { wasEditing, isEditing in
            if wasEditing && !isEditing { withAnimation(Motion.chrome) { shell.controlsVisible = false } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await app.rescan() }
                app.dropbox.appDidBecomeActive()
            } else {
                tabs.flushPositions()
                app.dropbox.appDidResignActive()
            }
            refreshReaderState()
        }
        .onChange(of: tabs.activeID) {
            app.audio.useScoreTempo(tabs.active?.score.tempo)
            refreshReaderState()
        }
        .onChange(of: usage.hasConsent) { refreshReaderState() }
        .onChange(of: settings.keepAwake) { refreshReaderState() }
        .onChange(of: shell.menu) { _, menu in if menu == nil { tabs.active?.reclaimKeyboardFocus() } }
        .onChange(of: shell.readerRequest) { _, request in
            guard let request else { return }
            shell.readerRequest = nil
            switch request {
            case .annotate: tabs.active?.beginAnnotating()
            case .metronome: shell.menu = .audio
            }
        }
        .onAppear(perform: refreshReaderState)
        .onOpenURL { url in Task { await app.open(externalURL: url) } }
        .fileImporter(isPresented: $shell.showingImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await app.importFiles(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let names = app.store.copyIntoDocuments(urls)
            Task { await app.importCopiedFiles(named: names) }
            return !names.isEmpty
        }
        .sheet(item: $shell.sheet, onDismiss: { tabs.active?.reclaimKeyboardFocus() }) { sheet in
            ShellSheetContent(sheet: sheet)
        }
        .alert("Error", isPresented: Binding(get: { app.errorMessage != nil }, set: { if !$0 { app.errorMessage = nil } })) {
            Button("OK") { app.errorMessage = nil }
        } message: {
            Text(app.errorMessage ?? "")
        }
    }

    private func refreshReaderState() {
        let isReading = tabs.active != nil && scenePhase == .active
        usage.sync(scoreID: tabs.active?.score.id, reading: isReading)
        faceEngine.setReaderVisible(isReading)
        UIApplication.shared.isIdleTimerDisabled = isReading && settings.keepAwake
    }
}

private struct ShellSheetContent: View {
    let sheet: ShellSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch sheet {
        case .faceSettings:
            NavigationStack { FaceGestureSettingsView() }
        case .properties(let score):
            PropertiesSheet(score: score)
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
        if let title = tabs.placeholderTitle {
            PlaceholderPage(title: title, reservesTitleBar: shell.controlsVisible && !settings.performanceMode)
        } else if let model = tabs.active {
            ReaderContent(
                model: model, options: settings.options, dimsPages: settings.pageDimming,
                reservesTitleBar: shell.controlsVisible && !settings.performanceMode)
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
    let reservesTitleBar: Bool
    @Environment(ShellModel.self) private var shell

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Theme.page.paper.ignoresSafeArea()
                Text(title)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.top, proxy.size.height * 0.276 - 11 + (reservesTitleBar ? 54 : 0))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { shell.toggleControls() }
        }
        .accessibilityIdentifier("reader.placeholder")
    }
}

private struct ReaderContent: View {
    let model: ReaderModel
    let options: ViewingOptions
    let dimsPages: Bool
    let reservesTitleBar: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let renderer = model.renderer {
                ReaderRepresentable(model: model, renderer: renderer, options: options, reservesTitleBar: reservesTitleBar)
                    .brightness(dimsPages && colorScheme == .dark ? -0.12 : 0)
            } else if model.isLoading {
                ProgressView().tint(Theme.reader.text)
            } else {
                ContentUnavailableView("Cannot open this PDF", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.reader.text)
            }
        }
    }
}
