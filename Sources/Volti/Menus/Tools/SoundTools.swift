import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: Piano

@MainActor
final class PianoSynth {
    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()

    init() {
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
    }

    func start() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            DebugLog.write("piano start failed: \(error.localizedDescription)")
        }
    }

    func tune(to pitch: Int) { sampler.globalTuning = PianoLayout.tuningCents(at: pitch) }
    func stop() { engine.stop() }

    func press(_ note: Int) { sampler.startNote(UInt8(note), withVelocity: 96, onChannel: 0) }
    func release(_ note: Int) { sampler.stopNote(UInt8(note), onChannel: 0) }
}

/// Full-width keyboard docked to the bottom of the reader.
struct PianoTool: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.scenePhase) private var phase
    @State private var synth = PianoSynth()
    @State private var held = Set<Int>()
    @State private var sustaining = false
    @State private var sustained = Set<Int>()
    @State private var showingSettings = false
    @AppStorage(PianoLayout.heightKey) private var height = PianoLayout.defaultHeight
    @AppStorage("piano.zoom") private var zoom = 0
    @AppStorage("piano.pitch") private var pitch = 440
    @AppStorage("piano.noteNames") private var noteNames = false
    @GestureState private var resizing: CGFloat = 0
    @State private var position: CGFloat = 0.5

    var body: some View {
        GeometryReader { proxy in
            let visible = min(proxy.size.height, PianoLayout.dockedHeight(height - resizing))
            let layout = PianoLayout(width: proxy.size.width, height: visible, zoom: zoom,
                                     names: noteNames, position: position)
            VStack(spacing: 0) {
                strip(layout)
                keyboard(layout)
                    .frame(height: max(0, visible - PianoLayout.stripHeight))
                    .contentShape(Rectangle())
                    .clipped()
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [.black.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 7)
                            .allowsHitTesting(false)
                    }
            }
            .onChange(of: layout) { releaseAll() }
            .frame(height: visible, alignment: .top)
            .background(Color.black)
            .clipped()
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onAppear {
            if !PianoLayout.pitches.contains(pitch) { pitch = 440 }
            if !PianoLayout.zoomSteps.contains(zoom) { zoom = 0 }
            synth.tune(to: pitch)
            synth.start()
        }
        .onChange(of: pitch) { _, value in synth.tune(to: value) }
        .onChange(of: phase) { if phase != .active { releaseAll() } }
        .onDisappear {
            releaseAll()
            synth.stop()
        }
    }

    private func strip(_ layout: PianoLayout) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").font(.system(size: 22))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace: .global)
                    .updating($resizing) { value, delta, _ in delta = value.translation.height }
                    .onEnded { height = PianoLayout.dockedHeight(height - $0.translation.height) })
                .accessibilityLabel("Keyboard height")
                .accessibilityAdjustableAction { direction in
                    height = PianoLayout.dockedHeight(height + (direction == .increment ? 10 : -10))
                }
            Button { toggleSustain() } label: {
                Image(systemName: sustaining ? "infinity.circle.fill" : "infinity.circle")
                    .font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Sustain")
            .accessibilityAddTraits(sustaining ? .isSelected : [])
            scrubber(layout)
            Button { showingSettings.toggle() } label: {
                Image(systemName: "gearshape").font(.system(size: 22))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Piano settings")
            .popover(isPresented: $showingSettings, arrowEdge: .bottom) { settings }
            Button { shell.dismissPanel() } label: {
                Image(systemName: "xmark").font(.system(size: 22, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(white: 0.25))
        .frame(height: PianoLayout.stripHeight)
        .background(Color(white: 0.94))
    }

    private var settings: some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Text("Note Names").gridColumnAlignment(.trailing)
                Toggle("Note Names", isOn: $noteNames).labelsHidden()
                    .tint(.white.opacity(0.4))
                    .gridColumnAlignment(.leading)
            }
            GridRow {
                Text("Zoom")
                Stepper("Zoom", value: $zoom, in: PianoLayout.zoomSteps).labelsHidden()
            }
            GridRow {
                Text(verbatim: "\(pitch) Hz")
                Stepper("Pitch", value: $pitch, in: PianoLayout.pitches).labelsHidden()
            }
        }
        .padding(.leading, 12)
        .frame(width: 212, height: 142)
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .presentationBackground(Color(white: 0.5))
        .presentationCompactAdaptation(.popover)
    }

    private func scrubber(_ layout: PianoLayout) -> some View {
        GeometryReader { proxy in
            let track = proxy.size.width
            let thumb = layout.thumbWidth(in: track)
            ZStack(alignment: .leading) {
                Capsule().strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                Capsule().fill(Color.white).shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                    .frame(width: thumb, height: 30)
                    .offset(x: (track - thumb) * position)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                position = layout.position(at: value.location.x, in: track)
            })
        }
        .frame(height: 34)
        .accessibilityLabel("Keyboard position")
        .accessibilityAdjustableAction { direction in
            position = min(1, max(0, position + (direction == .increment ? 0.05 : -0.05)))
        }
    }

    private func keyboard(_ layout: PianoLayout) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(PianoLayout.whiteKeys, id: \.self) { index in
                let note = PianoLayout.whiteNote(index)
                let x = layout.centre(index)
                key(note, isBlack: false)
                    .frame(width: layout.whiteWidth - 1, height: layout.whiteHeight)
                    .position(x: x, y: layout.whiteHeight / 2)
                if noteNames {
                    Text(verbatim: PianoLayout.label(note))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(white: 0.4))
                        .position(x: x, y: layout.whiteHeight + 16)
                        .accessibilityHidden(true)
                }
            }
            ForEach(PianoLayout.whiteKeys, id: \.self) { index in
                if let x = layout.blackCentre(after: index) {
                    key(PianoLayout.whiteNote(index) + 1, isBlack: true)
                        .frame(width: layout.blackWidth, height: layout.blackHeight)
                        .position(x: x, y: layout.blackHeight / 2)
                }
            }
        }
        .frame(width: layout.width)
    }

    private func releaseAll() {
        guard !held.isEmpty || !sustained.isEmpty else { return }
        held.union(sustained).forEach(synth.release)
        held.removeAll()
        sustained.removeAll()
    }

    private func toggleSustain() {
        sustaining.toggle()
        if !sustaining {
            sustained.subtracting(held).forEach(synth.release)
            sustained = []
        }
    }

    private func key(_ note: Int, isBlack: Bool) -> some View {
        let isDown = held.contains(note)
        return UnevenRoundedRectangle(bottomLeadingRadius: isBlack ? 2 : 4, bottomTrailingRadius: isBlack ? 2 : 4)
            .fill(isBlack ? (isDown ? Color(white: 0.35) : Color(white: 0.25)) : (isDown ? Theme.panel.accent.opacity(0.4) : Color.white))
            .modifier(PianoPress(begin: {
                guard held.insert(note).inserted else { return }
                if sustained.remove(note) != nil { synth.release(note) }
                synth.press(note)
            }, end: { cancelled in
                guard held.remove(note) != nil else { return }
                if sustaining && !cancelled { sustained.insert(note) } else { synth.release(note) }
            }))
            .accessibilityLabel(PianoLayout.label(note, spoken: true))
            .accessibilityAddTraits(.isButton)
    }
}

/// A cancelled drag resets gesture state without calling onEnded.
private struct PianoPress: ViewModifier {
    let begin: () -> Void
    let end: (Bool) -> Void
    @GestureState private var touching = false

    func body(content: Content) -> some View {
        content.gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { _ in begin() }
            .onEnded { _ in end(false) })
            .onChange(of: touching) { if !touching { end(true) } }
    }
}

// MARK: Record

@MainActor
@Observable
final class Recorder {
    private(set) var isRecording = false
    private(set) var level = 0.0
    private(set) var elapsed: TimeInterval = 0
    private(set) var recordings: [DiskFile] = []
    private(set) var owner: Score?
    @ObservationIgnored private var request: Task<Void, Never>?
    private(set) var permissionDenied = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?

    func reload() {
        let folder = AudioLibrary.directory
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        recordings = files
            .filter { $0 != recorder?.url && ScoreTrack.file($0.lastPathComponent).isRecording }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
            .compactMap { try? DiskFile(url: $0) }
    }

    func start(for score: Score?) {
        guard !isRecording, request == nil else { return }
        owner = nil
        request = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled, let self else { return }
            self.request = nil
            self.permissionDenied = !granted
            if granted { self.begin(for: score) }
        }
    }

    private func begin(for score: Score?) {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            try FileManager.default.createDirectory(at: AudioLibrary.directory, withIntermediateDirectories: true)
            let name = "\(UUID().uuidString.prefix(8))-Recording \(GeneratedPDF.timestamp).m4a"
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: AudioLibrary.url(for: name), settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { return }
            self.recorder = recorder
            owner = score
            level = 0
            elapsed = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let recorder = self.recorder else { return }
                    recorder.updateMeters()
                    self.level = min(1, max(0, 1 + Double(recorder.peakPower(forChannel: 0)) / 50))
                    self.elapsed = recorder.currentTime
                }
            }
        } catch {
            DebugLog.write("recording failed: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func stop() -> DiskFile? {
        request?.cancel()
        request = nil
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        reload()
        return try? DiskFile(url: recorder.url)
    }
}

private extension URL {
    var creationDate: Date? { (try? resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}

private extension DiskFile {
    var recordingTitle: String { (ScoreTrack.file(name).displayName as NSString).deletingPathExtension }

    func checkedRecordingURL() throws -> URL {
        let track = ScoreTrack.file(name)
        guard track.isRecording, try track.localURL() == url, try DiskFile(url: url) == self else {
            throw CocoaError(.fileReadUnknown)
        }
        return url
    }
}

private struct RecordingTransfer: Transferable {
    let file: DiskFile
    let app: AppModel

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Audio) { item in
            guard await item.app.restoringLibrary == false else { throw CocoaError(.fileReadUnknown) }
            return SentTransferredFile(try item.file.checkedRecordingURL())
        }
    }
}

struct RecordTool: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @State private var recorder = Recorder()
    @State private var player = AudioPreviewPlayer()
    @State private var playing: DiskFile?
    @Environment(LibraryModel.self) private var library
    @State private var pending: DiskFile?
    @State private var references: Set<ScoreTrack>?
    @State private var query = ""
    @State private var editing = false
    @State private var marked: [URL: DiskFile] = [:]
    @State private var renaming: DiskFile?
    @State private var deleting: DiskFile?
    @State private var working = false

    private var currentScore: Score? { library.score(id: tabs.active?.score.id) }
    private var recordings: [DiskFile] {
        let linked = Set(currentScore?.audioTracks ?? [])
        return recorder.recordings.filter { file in
            let track = ScoreTrack.file(file.name)
            guard linked.contains(track) || references?.contains(track) == false else { return false }
            return query.isEmpty || file.recordingTitle.localizedStandardContains(query)
        }
    }

    @Environment(ShellModel.self) private var shell
    @State private var showingList = false

    var body: some View {
        VStack {
            Spacer()
            HStack {
                pill
                Spacer()
            }
            .padding(.leading, recorder.isRecording ? 20 : 60)
            .padding(.bottom, 96)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .accessibilityHidden(showingList)
        .overlay {
            if showingList {
                Theme.panel.scrim.ignoresSafeArea().onTapGesture { closeList() }
                CenteredCard(width: 580, height: 660, respectsKeyboard: true) { list }
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(Motion.sheet(opening: showingList), value: showingList)
        .confirmationDialog("Save Recording?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { file in
            if let score = recorder.owner, !Restrictions.preventsMetadataEditing {
                Button("Save and Link to Score") { link(file, to: score) }
            }
            Button("Save") {}
            Button("Discard", role: .destructive) { delete(file) }
        }
        .onDisappear {
            recorder.stop()
            player.stop()
        }
    }

    private var pill: some View {
        HStack(spacing: 0) {
            roundButton("xmark", label: "Close") { shell.dismissPanel() }
            roundButton("line.3.horizontal", label: "Recordings") { showingList = true }
                .padding(.trailing, 12)
            Button {
                if recorder.isRecording {
                    pending = recorder.stop()
                } else {
                    recorder.start(for: currentScore)
                }
            } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 50, height: 50)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 5).fill(Theme.status.recording).frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "mic.fill").font(.system(size: 27)).foregroundStyle(Color(white: 0.66))
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record")
            .accessibilityIdentifier("menu.tool.record.toggle")
            if recorder.isRecording {
                ProgressView(value: recorder.level)
                    .frame(width: 84)
                    .padding(.horizontal, 12)
                    .tint(Theme.status.recording)
                    .accessibilityLabel("Recording Level")
                Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 17)).monospacedDigit().foregroundStyle(Theme.status.recording)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .glassCapsule()
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(white: 0.65))
                .frame(width: 28, height: 28).background(Color.white, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func finishEditing() {
        editing = false
        marked.removeAll()
    }

    private func closeList() {
        guard !working else { return }
        finishEditing()
        showingList = false
        query = ""
        references = nil
    }

    private var list: some View {
        let visible = recordings
        return VStack(spacing: 0) {
            CardHeader(title: "Recordings", topInset: 10, horizontalInset: 10, height: 64) {
                EmptyView()
            } trailing: {
                if editing {
                    CircleIconButton(symbol: "checkmark", label: "Done", iconSize: 22,
                                     tint: .white, fill: Theme.status.destructive, action: finishEditing)
                } else {
                    PillTextButton(title: "Edit") { editing = true }
                    CircleIconButton(symbol: "xmark", label: "Close", action: closeList)
                }
            }
            .background(Theme.panel.control.opacity(0.6))
            FindField(text: $query, prompt: "Search", identifier: "recordings.search", glass: true)
                .padding(.horizontal, 16)
            if recorder.permissionDenied {
                Text("Allow microphone access in Settings ▸ Privacy ▸ Microphone.")
                    .font(.system(size: 15)).foregroundStyle(Theme.status.destructive).padding()
            }
            List {
                ForEach(visible, id: \.url) { file in
                    if editing {
                        selectionRow(file)
                    } else {
                        row(file)
                    }
                }
            }
            .darkPanelList()
            .contentMargins(.bottom, editing ? 64 : 0, for: .scrollContent)
        }
        .overlay(alignment: .bottomTrailing) { if editing { actions(visible) } }
        .background { if let file = renaming { renamePrompt(file) } }
        .disabled(working || app.restoringLibrary)
        .onChange(of: currentScore?.id) { marked.removeAll() }
        .onChange(of: query) { marked.removeAll() }
        .animation(Motion.editToggle, value: editing)
        .task {
            recorder.reload()
            await refreshReferences()
        }
    }

    private func selectionRow(_ file: DiskFile) -> some View {
        let selected = marked[file.url] == file
        return HStack(spacing: 10) {
            SelectionCircle(isSelected: selected)
            Text(file.recordingTitle).font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .rowAction { marked[file.url] = selected ? nil : file }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .panelListRow(insetLeading: 16, selected: selected)
    }

    private func actions(_ visible: [DiskFile]) -> some View {
        // A replacement at the same URL must not inherit the previous selection.
        let chosen = visible.filter { marked[$0.url] == $0 }
        let single = chosen.count == 1 ? chosen.first : nil
        let linked = single.map { currentScore?.audioTracks.contains(.file($0.name)) == true } ?? false
        let unlinked = single.map { references?.contains(.file($0.name)) == false } ?? false
        return HStack(spacing: 12) {
            HStack(spacing: 12) {
                share(chosen).frame(width: 44, height: 44)
                Button("Rename", systemImage: "character.cursor.ibeam") { renaming = single }
                    .frame(width: 44, height: 44).disabled(single == nil || Restrictions.preventsMetadataEditing)
                Button {
                    if let single, let score = currentScore {
                        link(single, to: score, linked: false)
                        marked.removeAll()
                    }
                } label: {
                    Image(systemName: "mic")
                        .overlay(alignment: .trailing) {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 10)).offset(x: 6)
                        }
                        .accessibilityLabel("Remove")
                }
                .frame(width: 44, height: 44).disabled(!linked || Restrictions.preventsMetadataEditing)
                Button("Delete", systemImage: "trash") { deleting = single }
                    .frame(width: 44, height: 44)
                    .disabled(!unlinked || linked || Restrictions.preventsDeleting)
                    .confirmationDialog("Delete Recording?", isPresented: Binding(
                        get: { deleting != nil }, set: { if !$0 { deleting = nil } }
                    ), presenting: deleting) { file in
                        Button("Delete", role: .destructive) {
                            guard !Restrictions.preventsDeleting else { return }
                            delete(file)
                            marked.removeAll()
                        }
                    }
            }
            .labelStyle(.iconOnly)
            .glassCapsule()
            Menu {
                Button("Select All", systemImage: "checkmark.circle") {
                    marked = Dictionary(uniqueKeysWithValues: visible.map { ($0.url, $0) })
                }
                .disabled(chosen.count == visible.count)
                Button("Select None", systemImage: "circle") { marked.removeAll() }
                    .disabled(chosen.isEmpty)
            } label: {
                Image(systemName: "chevron.up.circle")
                    .foregroundStyle(Theme.panel.primaryText)
                    .frame(width: 44, height: 44)
                    .glassCircle()
            }
            .tint(nil)
            .accessibilityLabel("Selection")
        }
        .font(.system(size: 21))
        .tint(Theme.panel.primaryText)
        .padding(10)
    }

    private func share(_ files: [DiskFile]) -> some View {
        ShareLink(items: files.map { RecordingTransfer(file: $0, app: app) }) { item in
            SharePreview(item.file.recordingTitle)
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .disabled(files.isEmpty || app.restoringLibrary)
    }

    private func renamePrompt(_ file: DiskFile) -> some View {
        // The private recording namespace distinguishes takes from imported tracks.
        let prefix = "Recording "
        let stem = String(file.recordingTitle.dropFirst(prefix.count))
        return PanelPrompt(isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                           title: "Rename", initialValue: stem, action: "Rename", isValid: {
            let title = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return !title.isEmpty && title != stem && !title.contains("/")
        }) { input in
            guard !app.restoringLibrary, !working, !Restrictions.preventsMetadataEditing else { return }
            working = true
            Task {
                defer { working = false }
                do {
                    guard !app.restoringLibrary, !Restrictions.preventsMetadataEditing else { return }
                    let track = ScoreTrack.file(file.name)
                    let item = AudioFileItem(id: track, name: track.displayName, artist: nil, album: nil,
                                             isRecording: true, url: try file.checkedRecordingURL(), identity: file)
                    let title = prefix + input.trimmingCharacters(in: .whitespacesAndNewlines)
                    _ = try await app.store.renameAudioFile(item, to: title)
                    marked.removeAll()
                    recorder.reload()
                    await refreshReferences()
                } catch { app.errorMessage = error.localizedDescription }
            }
        }
    }

    private func refreshReferences() async {
        let updated = try? await app.store.audioReferences()
        guard !Task.isCancelled else { return }
        references = updated
    }

    private func delete(_ file: DiskFile) {
        guard !app.restoringLibrary else { return }
        Task {
            do {
                try await app.store.deleteRecording(file, in: AudioLibrary.directory)
                recorder.reload()
            } catch { app.errorMessage = error.localizedDescription }
            await refreshReferences()
        }
    }

    private func link(_ file: DiskFile, to score: Score, linked: Bool = true) {
        guard !app.restoringLibrary else { return }
        Task {
            guard !app.restoringLibrary, !Restrictions.preventsMetadataEditing else { return }
            do {
                _ = try file.checkedRecordingURL()
                try await app.store.linkAudio(file, linked: linked, to: score)
            } catch { app.errorMessage = error.localizedDescription }
            await refreshReferences()
        }
    }

    private func row(_ file: DiskFile) -> some View {
        let isPlaying = playing == file && player.isPlaying
        let name = file.name
        let linked = currentScore?.audioTracks.contains(.file(name)) == true
        return HStack(spacing: 14) {
            Button {
                player.stop()
                playing = nil
                guard !isPlaying else { return }
                guard let url = try? file.checkedRecordingURL() else {
                    recorder.reload()
                    return
                }
                player.toggle(url)
                if player.isPlaying { playing = file }
            } label: {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30)).foregroundStyle(Theme.panel.accent)
            }
            .buttonStyle(.borderless)
            Text(file.recordingTitle)
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            if let score = currentScore {
                Button(linked ? "Linked" : "Link to Score") { link(file, to: score) }
                .disabled(Restrictions.preventsMetadataEditing)
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.panel.accent)
            }
        }
        .frame(minHeight: 52)
        .panelListRow()
        .externalDragDrop { $0.draggable(RecordingTransfer(file: file, app: app)) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let score = currentScore, linked {
                Button("Remove", systemImage: "minus.circle") { link(file, to: score, linked: false) }
                    .tint(Theme.panel.removeAction)
                    .disabled(Restrictions.preventsMetadataEditing)
            } else if references?.contains(.file(name)) == false {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(file) }
                    .disabled(Restrictions.preventsDeleting)
            }
            share([file]).tint(Theme.panel.swipeAction)
        }
    }
}
