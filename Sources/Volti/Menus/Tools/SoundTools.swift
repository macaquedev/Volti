import AVFoundation
import SwiftUI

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

    func stop() { engine.stop() }

    func press(_ note: Int) { sampler.startNote(UInt8(note), withVelocity: 96, onChannel: 0) }
    func release(_ note: Int) { sampler.stopNote(UInt8(note), onChannel: 0) }
}

/// Full-width keyboard docked to the bottom of the reader, as forScore's Piano tool.
struct PianoTool: View {
    @Environment(ShellModel.self) private var shell
    @State private var synth = PianoSynth()
    @State private var firstWhite = 14
    @State private var held = Set<Int>()
    @State private var sustaining = false
    @State private var sustained = Set<Int>()

    private static let whiteOffsets = [0, 2, 4, 5, 7, 9, 11]
    private static let blackAfterWhite: [Int: Int] = [0: 1, 1: 3, 3: 6, 4: 8, 5: 10]
    private static let lowestC = 36
    private static let totalWhites = 35
    private static let visibleWhites = 20
    private static let stripHeight: CGFloat = 42
    private static let keysHeight: CGFloat = 258
    static let dockedHeight = stripHeight + keysHeight

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 0) {
                strip
                keyboard
            }
            .background(Color.white)
            .ignoresSafeArea(edges: .bottom)
        }
        .onAppear { synth.start() }
        .onDisappear {
            held.union(sustained).forEach(synth.release)
            synth.stop()
        }
    }

    private var strip: some View {
        HStack(spacing: 14) {
            Menu {
                ForEach([2, 3, 4, 5, 6], id: \.self) { octave in
                    Button("C\(octave)") { firstWhite = min((octave - 2) * 7, Self.totalWhites - Self.visibleWhites) }
                }
            } label: { Image(systemName: "line.3.horizontal").font(.system(size: 20)) }
                .accessibilityLabel("Jump to octave")
            Button { toggleSustain() } label: {
                Image(systemName: "infinity.circle").font(.system(size: 22))
                    .foregroundStyle(sustaining ? Theme.panel.accent : Color.black)
            }
            .accessibilityLabel("Sustain")
            scrubber
            Menu {
                Button("Piano") {}
            } label: { Image(systemName: "gearshape").font(.system(size: 22)) }
                .accessibilityLabel("Piano settings")
            Button { shell.dismissPanel() } label: { Image(systemName: "xmark").font(.system(size: 20, weight: .medium)) }
                .accessibilityLabel("Close")
        }
        .foregroundStyle(Color.black)
        .padding(.horizontal, 18)
        .frame(height: Self.stripHeight)
        .background(Color(white: 0.97))
    }

    private var scrubber: some View {
        GeometryReader { proxy in
            let travel = Self.totalWhites - Self.visibleWhites
            let pill = proxy.size.width * CGFloat(Self.visibleWhites) / CGFloat(Self.totalWhites)
            let x = (proxy.size.width - pill) * CGFloat(firstWhite) / CGFloat(travel)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.92))
                Capsule().fill(Color.white).shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                    .frame(width: pill).offset(x: x)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let fraction = (value.location.x - pill / 2) / max(proxy.size.width - pill, 1)
                firstWhite = min(max(Int((fraction * CGFloat(travel)).rounded()), 0), travel)
            })
        }
        .frame(height: 28)
        .accessibilityLabel("Keyboard position")
    }

    private var keyboard: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(Self.visibleWhites)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<Self.visibleWhites, id: \.self) { slot in
                        let note = whiteNote(firstWhite + slot)
                        key(note, label: note % 12 == 0 ? "C\(note / 12 - 1)" : nil, isBlack: false)
                            .frame(width: width, height: proxy.size.height)
                    }
                }
                ForEach(0..<Self.visibleWhites, id: \.self) { slot in
                    if let offset = Self.blackAfterWhite[(firstWhite + slot) % 7], firstWhite + slot + 1 < Self.totalWhites {
                        key(whiteNote(firstWhite + slot) - Self.whiteOffsets[(firstWhite + slot) % 7] + offset, label: nil, isBlack: true)
                            .frame(width: width * 0.58, height: proxy.size.height * 0.55)
                            .offset(x: width * CGFloat(slot + 1) - width * 0.29)
                    }
                }
            }
        }
        .frame(height: Self.keysHeight)
    }

    private func whiteNote(_ index: Int) -> Int { Self.lowestC + (index / 7) * 12 + Self.whiteOffsets[index % 7] }

    private func toggleSustain() {
        sustaining.toggle()
        if !sustaining {
            sustained.subtracting(held).forEach(synth.release)
            sustained = []
        }
    }

    private func key(_ note: Int, label: String?, isBlack: Bool) -> some View {
        let isDown = held.contains(note)
        return Rectangle()
            .fill(isBlack ? (isDown ? Color(white: 0.35) : Color(white: 0.16)) : (isDown ? Theme.panel.accent.opacity(0.4) : Color.white))
            .overlay(Rectangle().strokeBorder(Color.black.opacity(isBlack ? 0 : 0.35), lineWidth: 0.5))
            .overlay(alignment: .bottom) {
                if let label { Text(label).font(.system(size: 12)).foregroundStyle(.gray).padding(.bottom, 8) }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !held.contains(note) else { return }
                        held.insert(note)
                        sustained.remove(note)
                        synth.press(note)
                    }
                    .onEnded { _ in
                        held.remove(note)
                        if sustaining { sustained.insert(note) } else { synth.release(note) }
                    }
            )
            .accessibilityLabel(Self.name(of: note))
            .accessibilityAddTraits(.isButton)
    }

    private static func name(of note: Int) -> String {
        let pitch = ["C", "C sharp", "D", "D sharp", "E", "F", "F sharp", "G", "G sharp", "A", "A sharp", "B"][note % 12]
        return "\(pitch) \(note / 12 - 1)"
    }
}

// MARK: Record

@MainActor
@Observable
final class Recorder {
    private(set) var isRecording = false
    private(set) var level = 0.0
    private(set) var elapsed: TimeInterval = 0
    private(set) var recordings: [URL] = []
    private(set) var permissionDenied = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?

    init() { reload() }

    func reload() {
        let folder = AudioLibrary.directory
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        recordings = files
            .filter { $0.lastPathComponent.contains("Recording ") }
            .sorted { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
    }

    func start() async {
        guard !isRecording else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            permissionDenied = true
            return
        }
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
            isRecording = true
            elapsed = 0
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
    func stop() -> URL? {
        let url = recorder?.url
        recorder?.stop()
        recorder = nil
        timer?.invalidate()
        timer = nil
        isRecording = false
        reload()
        return url
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        reload()
    }
}

private extension URL {
    var creationDate: Date? { (try? resourceValues(forKeys: [.creationDateKey]))?.creationDate }
}

struct RecordTool: View {
    @Environment(AppModel.self) private var app
    @Environment(TabsModel.self) private var tabs
    @State private var recorder = Recorder()
    @State private var player = AudioPreviewPlayer()
    @State private var playing: URL?
    @Environment(LibraryModel.self) private var library
    @State private var pending: URL?
    @State private var owner: Int64?

    private var currentScore: Score? { library.score(id: tabs.active?.score.id) }
    private var recordings: [URL] {
        let elsewhere = Set(library.scores.filter { $0.id != currentScore?.id }.compactMap(\.audioFilename))
        return recorder.recordings.filter { url in
            currentScore?.audioFilename == url.lastPathComponent || !elsewhere.contains(url.lastPathComponent)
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
            .padding(.leading, 20)
            .padding(.bottom, 24)
        }
        .confirmationDialog("Save Recording?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { url in
            if let score = library.score(id: owner), score.audioFilename == nil {
                Button("Save and Link to Score") { link(url, to: score) }
            }
            Button("Save") {}
            Button("Discard", role: .destructive) { recorder.delete(url) }
        }
        .onDisappear {
            recorder.stop()
            player.stop()
        }
    }

    private var pill: some View {
        HStack(spacing: 12) {
            roundButton("xmark", label: "Close", size: 34) { shell.dismissPanel() }
            roundButton("line.3.horizontal", label: "Recordings", size: 34) { showingList = true }
                .popover(isPresented: $showingList) { list.frame(width: 420, height: 380).panelSurface() }
            Button {
                if recorder.isRecording {
                    pending = recorder.stop()
                } else {
                    owner = tabs.active?.score.id
                    Task { await recorder.start() }
                }
            } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 64, height: 64)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 5).fill(Theme.status.recording).frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "mic").font(.system(size: 30, weight: .light)).foregroundStyle(Color(white: 0.55))
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record")
            .accessibilityIdentifier("menu.tool.record.toggle")
            if recorder.isRecording {
                ProgressView(value: recorder.level)
                    .frame(width: 84)
                    .tint(Theme.status.recording)
                    .accessibilityLabel("Recording Level")
                Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 17)).monospacedDigit().foregroundStyle(Theme.status.recording)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }

    private func roundButton(_ symbol: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(white: 0.45))
                .frame(width: size, height: size).background(Color.white, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var list: some View {
        VStack(spacing: 0) {
            if recorder.permissionDenied {
                Text("Allow microphone access in Settings ▸ Privacy ▸ Microphone.")
                    .font(.system(size: 15)).foregroundStyle(Theme.status.destructive).padding()
            }
            List {
                Section {
                    ForEach(recordings, id: \.self) { url in row(url) }
                    if recordings.isEmpty {
                        Text("Recordings appear here.").foregroundStyle(Theme.panel.secondaryText).panelListRow()
                    }
                } header: {
                    PanelSectionHeader(title: "Recordings", size: 17)
                }
            }
            .darkPanelList()
        }
    }

    private func link(_ url: URL?, to score: Score) {
        guard let id = score.id else { return }
        Task {
            do { try await app.store.linkAudio(url?.lastPathComponent, to: id) }
            catch { app.errorMessage = error.localizedDescription }
        }
    }

    private func row(_ url: URL) -> some View {
        let name = url.lastPathComponent
        return HStack(spacing: 14) {
            Button {
                if playing == url { player.stop(); playing = nil } else { player.stop(); player.toggle(url); playing = url }
            } label: {
                Image(systemName: playing == url && player.isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30)).foregroundStyle(Theme.panel.accent)
            }
            .buttonStyle(.borderless)
            Text(AudioLibrary.displayName(for: name).replacingOccurrences(of: ".m4a", with: ""))
                .font(.system(size: 17)).foregroundStyle(Theme.panel.primaryText)
            Spacer()
            if let score = currentScore {
                Button(score.audioFilename == name ? "Linked" : "Link to Score") { link(url, to: score) }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.panel.accent)
            }
        }
        .frame(minHeight: 52)
        .panelListRow()
        .draggable(url)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let score = currentScore, score.audioFilename == name {
                Button("Remove", systemImage: "minus.circle") { link(nil, to: score) }
                    .tint(Theme.panel.removeAction)
            } else if !library.trashedScores.contains(where: { $0.audioFilename == name }) {
                Button("Delete", systemImage: "trash", role: .destructive) { recorder.delete(url) }
            }
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                .tint(Theme.panel.swipeAction)
        }
    }
}
